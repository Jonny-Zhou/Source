import Compression
import CryptoKit
import Network
import Security
import SwiftUI
import UIKit
import Photos
import QuickLook
import UniformTypeIdentifiers

/// Completed-files section of the merged downloads page:
/// storage bar, date grouping and per-file actions
/// (share / save to Photos / save to Files / delete).
/// Active downloads render above this section in
/// DownloadsView; the kind filter is shared by both.
/// Layout is list rows or an icon grid; edit mode adds
/// selection circles (batch share/delete live in the
/// downloads page's bottom bar).
struct CompletedFilesSection: View {
    @EnvironmentObject private var manager: DownloadManager
    let kindFilter: FileKind?
    let displayMode: FileDisplayMode
    let isEditing: Bool
    @Binding var selection: Set<UUID>
    @State private var shareItem: ShareItem?
    @State private var exportItem: ShareItem?
    @State private var noticeAlert: PhotoSaveAlert?
    @State private var savingIDs: Set<UUID> = []
    @State private var installingIDs: Set<UUID> = []
    @State private var openSwipeID: UUID?
    @State private var previewItem: ShareItem?
    @State private var showClearConfirm = false
    /// Package kinds read from file content, by task.
    /// The name a download landed under cannot decide
    /// (links hand out `com.jingdong.app.mall`, `….bin`),
    /// so detection runs per completed file and the
    /// result drives the 安装 capsule, the format
    /// capsule and the icon. `detectedForName` records
    /// which file name a result belongs to, so a
    /// rename re-runs detection.
    @State private var detectedKinds: [UUID: InstallPackageKind] = [:]
    @State private var detectedForName: [UUID: String] = [:]
    @State private var renameTask: DownloadTask?
    @State private var renameText = ""

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            sectionHeader
            storageCard
            if filtered.isEmpty {
                completedEmpty
            } else {
                ForEach(dateGroups, id: \.title) { group in
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Text(group.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if displayMode == .grid {
                            LazyVGrid(columns: gridColumns, spacing: 10) {
                                ForEach(group.tasks) { task in
                                    fileTile(task)
                                }
                            }
                        } else {
                            ForEach(group.tasks) { task in
                                if isEditing {
                                    fileRow(task)
                                } else {
                                    swipeRow(task)
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(url: item.url)
        }
        .sheet(item: $previewItem) { item in
            QuickLookPreview(url: item.url) { previewItem = nil }
        }
        .fileExporter(
            isPresented: Binding(get: { exportItem != nil }, set: { if !$0 { exportItem = nil } }),
            document: exportItem.map { ExportFileDocument(url: $0.url) },
            contentType: .data,
            defaultFilename: exportItem?.url.lastPathComponent
        ) { _ in
            exportItem = nil
        }
        .alert(item: $noticeAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("好"))
            )
        }
        .alert("清理全部已完成文件？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) {
                openSwipeID = nil
                manager.clearCompleted()
            }
        } message: {
            Text("将删除 \(manager.completedTasks.count) 个已完成文件，此操作不可撤销。")
        }
        .alert("重命名", isPresented: Binding(get: { renameTask != nil }, set: { if !$0 { renameTask = nil } })) {
            TextField("文件名", text: $renameText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { renameTask = nil }
            Button("重命名") {
                if let task = renameTask {
                    rename(task, to: renameText)
                }
                renameTask = nil
            }
        } message: {
            Text("文件与下载记录会同步改名，图标和安装标按内容重新识别。")
        }
        .task(id: detectionKey) {
            await detectPackageKinds()
        }
    }

    /// Changes whenever a completed file appears or
    /// is renamed, re-running content detection.
    private var detectionKey: String {
        manager.completedTasks.map { "\($0.id.uuidString)|\($0.fileName)" }.joined(separator: ";")
    }

    private func detectPackageKinds() async {
        for task in manager.completedTasks {
            if detectedForName[task.id] == task.fileName { continue }
            let fileURL = manager.fileURL(for: task)
            let kind = await Task.detached(priority: .utility) {
                PackageInspector.detectKind(fileURL)
            }.value
            detectedForName[task.id] = task.fileName
            if let kind {
                detectedKinds[task.id] = kind
            } else {
                detectedKinds[task.id] = nil
            }
        }
    }

    private func rename(_ task: DownloadTask, to newName: String) {
        switch manager.renameCompleted(task.id, to: newName) {
        case .success:
            detectedKinds[task.id] = nil
            detectedForName[task.id] = nil
            FluxLog.write("rename ok: \(task.fileName) -> \(newName)")
        case .failure(let message):
            noticeAlert = PhotoSaveAlert(title: "重命名未完成", message: message)
        }
    }

    private var sectionHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text("已完成文件")
                .font(.subheadline.weight(.semibold))
            Text("\(manager.completedTasks.count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            Spacer()
            // Hidden while editing: batch delete in the
            // bottom bar owns removal then, and the two
            // would fight over the same files.
            if !manager.completedTasks.isEmpty && !isEditing {
                // Cleanup asks first (Jonny 2026-12-21):
                // one tap here wipes every completed
                // file, so a confirmation stands between
                // the tap and the wipe. The button sits
                // at this row's trailing edge, spaced
                // away from the 编辑 button above.
                Button {
                    showClearConfirm = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash")
                            .font(.caption.weight(.semibold))
                        Text("一键清理")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("一键清理全部已完成文件")
            }
        }
    }

    // MARK: Storage card

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("存储占用")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(Format.bytes(totalBytes))
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
            }
            segmentedBar
            legend
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var segmentedBar: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(kindTotals, id: \.kind) { entry in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(entry.kind.color)
                        .frame(width: max(3, geo.size.width * CGFloat(entry.bytes) / CGFloat(max(1, totalBytes))))
                }
                if kindTotals.isEmpty {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.primary.opacity(0.10))
                }
            }
        }
        .frame(height: 8)
    }

    private var legend: some View {
        FlowLayout(spacing: 10) {
            ForEach(kindTotals, id: \.kind) { entry in
                HStack(spacing: 4) {
                    Circle().fill(entry.kind.color).frame(width: 7, height: 7)
                    Text("\(entry.kind.label) \(Format.bytes(entry.bytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if kindTotals.isEmpty {
                Text("暂无文件")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var totalBytes: Int64 {
        manager.completedTasks.reduce(0) { $0 + max(0, $1.totalBytes) }
    }

    private var kindTotals: [(kind: FileKind, bytes: Int64)] {
        var totals: [FileKind: Int64] = [:]
        for task in manager.completedTasks {
            totals[FileKind.of(fileName: task.fileName), default: 0] += max(0, task.totalBytes)
        }
        return totals
            .map { (kind: $0.key, bytes: $0.value) }
            .sorted { $0.bytes > $1.bytes }
    }

    // MARK: Rows

    /// The kind a task filters and labels by: content
    /// detection wins over the name's suffix.
    private func fileKind(for task: DownloadTask) -> FileKind {
        if detectedForName[task.id] == task.fileName, let detected = detectedKinds[task.id] {
            switch detected {
            case .ipa: return .ipa
            case .apk, .xapk: return .program
            }
        }
        return FileKind.of(fileName: task.fileName)
    }

    private var filtered: [DownloadTask] {
        guard let kindFilter else { return manager.completedTasks }
        return manager.completedTasks.filter { fileKind(for: $0) == kindFilter }
    }

    private struct DateGroup {
        let title: String
        let tasks: [DownloadTask]
    }

    private var dateGroups: [DateGroup] {
        let calendar = Calendar.current
        var today: [DownloadTask] = []
        var yesterday: [DownloadTask] = []
        var earlier: [DownloadTask] = []
        for task in filtered {
            let date = task.finishedAt ?? task.createdAt
            if calendar.isDateInToday(date) {
                today.append(task)
            } else if calendar.isDateInYesterday(date) {
                yesterday.append(task)
            } else {
                earlier.append(task)
            }
        }
        var groups: [DateGroup] = []
        if !today.isEmpty { groups.append(DateGroup(title: "今天", tasks: today)) }
        if !yesterday.isEmpty { groups.append(DateGroup(title: "昨天", tasks: yesterday)) }
        if !earlier.isEmpty { groups.append(DateGroup(title: "更早", tasks: earlier)) }
        return groups
    }

    /// Swipe wrapper: left reveals 删除 (tap deletes
    /// directly, no confirmation dialog — the swipe
    /// reveal itself is the deliberate first step),
    /// right reveals 保存到相册 for media / 分享 otherwise.
    /// The … menu stays for the full action set.
    private func swipeRow(_ task: DownloadTask) -> some View {
        let kind = FileKind.of(fileName: task.fileName)
        let isMedia = kind == .video || kind == .image
        return SwipeFileRow(
            id: task.id,
            openID: $openSwipeID,
            leadingTitle: isMedia ? "保存到相册" : "分享",
            leadingIcon: isMedia ? "photo" : "square.and.arrow.up",
            onLeading: {
                if isMedia {
                    saveToPhotos(task)
                } else {
                    shareItem = ShareItem(url: manager.fileURL(for: task))
                }
            },
            onDelete: { manager.deleteCompleted(task.id) }
        ) {
            fileRow(task)
        }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    /// Tap behaviour shared by rows and tiles: editing
    /// toggles selection; otherwise an open swipe row
    /// just closes, and the file previews (QuickLook)
    /// or falls back to the share sheet.
    private func tapFile(_ task: DownloadTask) {
        if isEditing {
            toggleSelection(task.id)
            return
        }
        if openSwipeID == task.id {
            openSwipeID = nil
            return
        }
        let url = manager.fileURL(for: task)
        if QLPreviewController.canPreview(url as NSURL) {
            previewItem = ShareItem(url: url)
        } else {
            shareItem = ShareItem(url: url)
        }
    }

    private func selectionCircle(selected: Bool) -> some View {
        ZStack {
            Circle().fill(selected ? Color.accentColor : Color.clear)
            Circle().strokeBorder(
                selected ? Color.accentColor : Color.secondary.opacity(0.6),
                lineWidth: 1.5
            )
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
    }

    private func fileRow(_ task: DownloadTask) -> some View {
        let kind = fileKind(for: task)
        let selected = selection.contains(task.id)
        return HStack(spacing: 10) {
            if isEditing {
                selectionCircle(selected: selected)
            }
            PackageIconView(fileURL: manager.fileURL(for: task), fileName: task.fileName, detectedKind: detectedKinds[task.id])
            VStack(alignment: .leading, spacing: 3) {
                Text(task.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .truncationMode(.tail)
                HStack(spacing: 6) {
                    Text(kind.label)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(kind.color.opacity(0.15), in: Capsule())
                        .foregroundStyle(kind.color)
                    if !isEditing, let installKind = installKind(for: task) {
                        installCapsule(task, kind: installKind)
                    }
                    Text("\(Format.bytes(task.totalBytes))\(task.finishedAt.map { " · " + Format.date($0) } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let warning = task.errorMessage, !warning.isEmpty {
                    // Completed-with-warning (e.g. GIF
                    // conversion failed, MP4 kept): say
                    // so on the row, not silently.
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                        .lineLimit(2)
                }
            }
            Spacer()
            if savingIDs.contains(task.id) {
                ProgressView()
                    .controlSize(.small)
            }
            if !isEditing {
                Menu {
                    fileActions(task)
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(11)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            if isEditing && selected {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { tapFile(task) }
        .contextMenu {
            if !isEditing {
                fileActions(task)
            }
        }
    }

    /// Grid tile: format badge on top, name and size
    /// centered below. Edit mode puts the selection
    /// circle at the top-leading corner and outlines
    /// selected tiles.
    private func fileTile(_ task: DownloadTask) -> some View {
        let selected = selection.contains(task.id)
        return VStack(spacing: 6) {
            PackageIconView(fileURL: manager.fileURL(for: task), fileName: task.fileName, size: 52, detectedKind: detectedKinds[task.id])
            Text(task.fileName)
                .font(.system(size: 12, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .truncationMode(.tail)
            Text(Format.bytes(task.totalBytes))
                .font(.caption2)
                .foregroundStyle(.secondary)
            if savingIDs.contains(task.id) {
                ProgressView()
                    .controlSize(.small)
            } else if !isEditing, let installKind = installKind(for: task) {
                installCapsule(task, kind: installKind)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            if isEditing && selected {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .overlay(alignment: .topLeading) {
            if isEditing {
                selectionCircle(selected: selected)
                    .padding(8)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { tapFile(task) }
        .contextMenu {
            if !isEditing {
                fileActions(task)
            }
        }
    }

    @ViewBuilder
    private func fileActions(_ task: DownloadTask) -> some View {
        let kind = FileKind.of(fileName: task.fileName)
        if let installKind = installKind(for: task) {
            Button {
                install(task, kind: installKind)
            } label: {
                MenuRowLabel(title: "安装", systemImage: "arrow.down.app")
            }
            .disabled(installingIDs.contains(task.id))
        }
        Button {
            shareItem = ShareItem(url: manager.fileURL(for: task))
        } label: {
            MenuRowLabel(title: "分享", systemImage: "square.and.arrow.up")
        }
        if kind == .video || kind == .image {
            Button {
                saveToPhotos(task)
            } label: {
                MenuRowLabel(title: "保存到相册", systemImage: "photo")
            }
            .disabled(savingIDs.contains(task.id))
        }
        if task.gifFailed == true {
            Button {
                manager.retryGifConversion(task.id)
            } label: {
                MenuRowLabel(title: "重新转换 GIF", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        Button {
            exportItem = ShareItem(url: manager.fileURL(for: task))
        } label: {
            MenuRowLabel(title: "保存到文件", systemImage: "folder")
        }
        Button {
            renameText = task.fileName
            renameTask = task
        } label: {
            MenuRowLabel(title: "重命名", systemImage: "pencil")
        }
        Divider()
        Button(role: .destructive) {
            manager.deleteCompleted(task.id)
        } label: {
            MenuRowLabel(title: "删除", systemImage: "trash", destructive: true)
        }
    }

    // MARK: Install to container

    /// Which completed files get the 安装 capsule: IPA/APK
    /// while running inside a container host. zContainer
    /// installs both; LiveContainer's install entry takes
    /// IPA only (it has no Android runtime), so APK rows
    /// stay share-only there. Standalone (enterprise-signed
    /// on the real device) shows no capsule at all.
    private func installKind(for task: DownloadTask) -> InstallPackageKind? {
        // Content decides once detection has run; the
        // suffix only stands in until then, so a
        // package the link named `….mall` or `….bin`
        // still gets its capsule, and a misnamed file
        // loses the wrong one.
        let kind: InstallPackageKind?
        if detectedForName[task.id] == task.fileName {
            kind = detectedKinds[task.id]
        } else {
            switch (task.fileName as NSString).pathExtension.lowercased() {
            case "ipa": kind = .ipa
            case "apk": kind = .apk
            case "xapk": kind = .xapk
            default: kind = nil
            }
        }
        guard let kind else { return nil }
        switch ContainerHost.info.kind {
        case .zContainer:
            return kind
        case .liveContainer:
            return kind == .ipa ? .ipa : nil
        case .standalone:
            return nil
        }
    }

    private func installCapsule(_ task: DownloadTask, kind: InstallPackageKind) -> some View {
        let sending = installingIDs.contains(task.id)
        return Button {
            install(task, kind: kind)
        } label: {
            HStack(spacing: 4) {
                if sending {
                    ProgressView()
                        .controlSize(.mini)
                    Text("发送中")
                } else {
                    Image(systemName: "arrow.down.app")
                    Text("安装")
                }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
            .foregroundStyle(Color.accentColor)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(sending)
        .accessibilityLabel("安装 \(task.fileName)")
    }

    private func install(_ task: DownloadTask, kind: InstallPackageKind) {
        guard !installingIDs.contains(task.id) else { return }
        installingIDs.insert(task.id)
        openSwipeID = nil
        let fileURL = manager.fileURL(for: task)
        let originURL = task.url
        let fileName = task.fileName
        FluxLog.write("install tap: \(fileName) kind=\(kind.rawValue) host=\(ContainerHost.info.kind.rawValue)")
        Task { @MainActor in
            let outcome = await ContainerInstaller.install(fileURL: fileURL, kind: kind, originURL: originURL)
            installingIDs.remove(task.id)
            FluxLog.write("install outcome: \(fileName) \(outcome.logText)")
            noticeAlert = PhotoSaveAlert(title: outcome.title, message: outcome.message)
        }
    }

    private func saveToPhotos(_ task: DownloadTask) {
        guard !savingIDs.contains(task.id) else { return }
        savingIDs.insert(task.id)
        let url = manager.fileURL(for: task)
        let kind = FileKind.of(fileName: task.fileName)
        Task { @MainActor in
            let result = await PhotoLibrarySaver.save(url: url, kind: kind)
            savingIDs.remove(task.id)
            switch result {
            case .success:
                FluxLog.write("photo save ok: \(task.fileName)")
                noticeAlert = PhotoSaveAlert(
                    title: "已保存到相册",
                    message: task.fileName
                )
            case .failure(let error):
                FluxLog.write("photo save failed: \(task.fileName) \(error.localizedDescription)")
                noticeAlert = PhotoSaveAlert(
                    title: "保存失败",
                    message: error.localizedDescription
                )
            }
        }
    }

    private var completedEmpty: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray")
                .foregroundStyle(.secondary)
            Text(manager.completedTasks.isEmpty ? "暂无已完成文件，下载完成后会出现在这里。" : "这个类别下暂无已完成文件。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(11)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Custom swipe actions for file rows (the page is a
/// ScrollView, not a List, so native swipeActions are
/// unavailable). Horizontal-dominant drags reveal the
/// actions; a long left swipe deletes directly (the
/// system full-swipe delete behaviour, no dialog).
/// Only one row stays open at a time.
struct SwipeFileRow<Content: View>: View {
    let id: UUID
    @Binding var openID: UUID?
    let leadingTitle: String
    let leadingIcon: String
    let onLeading: () -> Void
    let onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0

    private let actionWidth: CGFloat = 84

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                actionButton(title: leadingTitle, icon: leadingIcon, color: .accentColor) {
                    close()
                    onLeading()
                }
                .opacity(offset > 8 ? 1 : 0)
                Spacer(minLength: 0)
                actionButton(title: "删除", icon: "trash", color: .red) {
                    close()
                    onDelete()
                }
                .opacity(offset < -8 ? 1 : 0)
            }
            content()
                .offset(x: offset)
                .simultaneousGesture(dragGesture)
                .onTapGesture {
                    if offset != 0 { close() }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onChange(of: openID) { newValue in
            if newValue != id && offset != 0 {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { offset = 0 }
                baseOffset = 0
            }
        }
    }

    private func actionButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: actionWidth)
            .frame(maxHeight: .infinity)
            // Rounded like the card (16pt): a square
            // red block clashed with the card's
            // corners when revealed.
            .background(color, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let w = value.translation.width
                let h = value.translation.height
                guard abs(w) > abs(h) * 1.2 else { return }
                let proposed = baseOffset + w
                offset = min(actionWidth, max(-actionWidth - 60, proposed))
                if offset != 0 { openID = id }
            }
            .onEnded { value in
                let w = value.translation.width
                let h = value.translation.height
                guard abs(w) > abs(h) * 1.2 else {
                    snap(to: baseOffset)
                    return
                }
                if offset < -actionWidth - 40 {
                    close()
                    onDelete()
                } else if offset < -actionWidth / 2 {
                    snap(to: -actionWidth)
                } else if offset > actionWidth / 2 {
                    snap(to: actionWidth)
                } else {
                    snap(to: 0)
                }
            }
    }

    private func snap(to target: CGFloat) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { offset = target }
        baseOffset = target
        openID = target == 0 ? nil : id
    }

    private func close() {
        snap(to: 0)
    }
}

/// QuickLook preview for downloaded files (video,
/// images, PDFs, text, audio and more). Wrapped in a
/// navigation controller so the system Done button is
/// always visible: a bare QLPreviewController in a
/// SwiftUI sheet shows no close button, and video
/// playback controls can swallow the sheet's
/// swipe-down gesture. Done sits in the navigation
/// bar, above the preview content, so playback
/// controls never cover it.
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(url: url, onClose: onClose) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: context.coordinator,
            action: #selector(Coordinator.close)
        )
        let navigation = UINavigationController(rootViewController: controller)
        // Keep the sheet's swipe-down-to-dismiss gesture.
        navigation.isModalInPresentation = false
        return navigation
    }

    func updateUIViewController(_ vc: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        let onClose: () -> Void
        init(url: URL, onClose: @escaping () -> Void) {
            self.url = url
            self.onClose = onClose
        }
        @objc func close() { onClose() }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct PhotoSaveAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Saves downloaded media into the system photo library
/// with add-only authorization (the app never reads the
/// library). Unsupported containers (mkv/webm/…) fail
/// with an honest message instead of a silent no-op.
enum PhotoLibrarySaver {
    enum SaveError: LocalizedError {
        case missingFile
        case unsupportedVideo(String)
        case denied
        case restricted
        case system(String)

        var errorDescription: String? {
            switch self {
            case .missingFile:
                return "文件已不存在，可能已被删除。"
            case .unsupportedVideo(let ext):
                return "相册不支持 \(ext) 格式的视频，可以先保存到文件再用播放器打开。"
            case .denied:
                return "相册权限未开启。请到系统设置 > 隐私与安全性 > 照片中允许 FluxGo 添加照片，再重试。"
            case .restricted:
                return "此设备限制了相册访问，无法保存。"
            case .system(let message):
                return "系统保存失败：\(message)"
            }
        }
    }

    /// Containers the photo library accepts for video.
    private static let photoVideoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static func save(url: URL, kind: FileKind) async -> Result<Void, SaveError> {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure(.missingFile)
        }
        if kind == .video {
            let ext = url.pathExtension.lowercased()
            guard photoVideoExtensions.contains(ext) else {
                return .failure(.unsupportedVideo(ext.isEmpty ? "未知" : ext))
            }
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            break
        case .notDetermined:
            let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard granted == .authorized || granted == .limited else {
                return .failure(granted == .restricted ? .restricted : .denied)
            }
        case .restricted:
            return .failure(.restricted)
        default:
            return .failure(.denied)
        }
        return await performSave(url: url, kind: kind)
    }

    private static func performSave(url: URL, kind: FileKind) async -> Result<Void, SaveError> {
        await withCheckedContinuation { continuation in
            var created = false
            PHPhotoLibrary.shared().performChanges({
                if kind == .video {
                    created = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) != nil
                } else {
                    // Explicit resource type: a .gif must
                    // land in Photos as an animated GIF,
                    // never as a still or a video.
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    if let type = UTType(filenameExtension: url.pathExtension.lowercased()) {
                        options.uniformTypeIdentifier = type.identifier
                    }
                    request.addResource(with: .photo, fileURL: url, options: options)
                    created = true
                }
            }) { success, error in
                if success && created {
                    continuation.resume(returning: .success(()))
                } else if let error {
                    continuation.resume(returning: .failure(.system(error.localizedDescription)))
                } else {
                    continuation.resume(returning: .failure(.system("相册未接受这个文件。")))
                }
            }
        }
    }
}

/// Minimal wrapping layout for the storage legend.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Batch share from edit mode: every selected file in
/// one system share sheet.
struct MultiShareItem: Identifiable {
    let urls: [URL]
    var id: String { urls.map(\.path).joined(separator: "|") }
}

struct MultiActivityView: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ExportFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws {
        url = FileManager.default.temporaryDirectory.appending(path: "export")
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: .immediate)
    }
}

// MARK: - Container install

enum InstallPackageKind: String {
    case ipa
    case apk
    case xapk

    /// Format capsule text/color for a package whose
    /// kind was read from its content (the file name's
    /// suffix may say something else entirely).
    var badgeText: String {
        switch self {
        case .ipa: return "IPA"
        case .apk: return "APK"
        case .xapk: return "XAPK"
        }
    }

    var badgeColor: Color {
        switch self {
        case .ipa: return Color(red: 0.07, green: 0.68, blue: 0.65)
        case .apk: return Color(red: 0.22, green: 0.72, blue: 0.28)
        case .xapk: return Color(red: 0.10, green: 0.55, blue: 0.35)
        }
    }
}

struct InstallOutcome {
    var title: String
    var message: String
    var logText: String

    static func sent(_ message: String, log: String) -> InstallOutcome {
        InstallOutcome(title: "已发送安装", message: message, logText: log)
    }

    static func failed(_ message: String) -> InstallOutcome {
        InstallOutcome(title: "安装未完成", message: message, logText: "failed: \(message)")
    }
}

/// Which container hosts this FluxGo process, detected the
/// same way SourceBox detects it: the host bundle on
/// argv[0]'s path, the Zeus manifest in the shared group,
/// and the host home the bootstrap exports — never from
/// canOpenURL alone, which cannot tell the running host
/// from another installed container. An enterprise-signed
/// standalone copy resolves to `.standalone`: its argv[0]
/// .app is FluxGo itself and no Zeus manifest exists.
enum HostKind: String {
    case zContainer
    case liveContainer
    case standalone
}

struct ContainerHostInfo {
    var kind: HostKind
    /// The host's URL scheme (livecontainer/livecontainer2/… or zcontainer).
    var scheme: String
    /// Host home directory when running as a guest.
    var hostHome: URL?
    /// Guest runs in a LiveProcess appex (host UI is a
    /// separate process). Classic guests share the host
    /// process and must switch to the UI.
    var isLiveProcess: Bool
    var hostBundleID: String?

    var displayName: String {
        switch kind {
        case .zContainer: return "zContainer"
        case .liveContainer: return "LiveContainer"
        case .standalone: return "容器"
        }
    }
}

enum ContainerHost {
    /// Detected once per process; the host cannot change
    /// within a process lifetime.
    static let info: ContainerHostInfo = detect()

    /// The Zeus app-group container zContainer writes its
    /// manifest into, resolved once per process.
    static let zeusRoot: URL? = resolveZeusGroupRoot()

    private static func detect() -> ContainerHostInfo {
        let fm = FileManager.default
        let argv0 = ProcessInfo.processInfo.arguments.first ?? ""
        let isLiveProcess = argv0.contains(".appex/")

        // Host bundle: argv[0] is the host executable in
        // classic mode, the LiveProcess appex executable
        // in window mode, and FluxGo's own executable
        // standalone. The first .app component on the
        // path is the host app bundle.
        var hostBundleID: String?
        var hostScheme: String?
        if let appRange = argv0.range(of: ".app/") {
            let bundlePath = String(argv0[..<appRange.upperBound].dropLast())
            let plistURL = URL(fileURLWithPath: bundlePath).appending(path: "Info.plist", directoryHint: .notDirectory)
            if let data = try? Data(contentsOf: plistURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                hostBundleID = plist["CFBundleIdentifier"] as? String
                if let types = plist["CFBundleURLTypes"] as? [[String: Any]],
                   let schemes = types.first?["CFBundleURLSchemes"] as? [String] {
                    hostScheme = schemes.first
                }
            }
        }

        // Host home: LC/ZC bootstrap exports LC_HOME_PATH
        // (the host HOME before the guest home remap); the
        // guest Applications folder's grandparent is the
        // same place.
        let env = ProcessInfo.processInfo.environment
        var homeCandidates: [String] = []
        if let value = env["LC_HOME_PATH"], !value.isEmpty {
            homeCandidates.append(value)
        }
        for (key, value) in env where key.hasSuffix("HOME_PATH") && !value.isEmpty && value != env["HOME"] {
            if !homeCandidates.contains(value) {
                homeCandidates.append(value)
            }
        }
        var hostHome: URL?
        for value in homeCandidates where value != env["HOME"] {
            let candidate = URL(fileURLWithPath: value)
            if fm.fileExists(atPath: candidate.appending(path: "Documents", directoryHint: .isDirectory).path) {
                hostHome = candidate
                break
            }
        }
        if hostHome == nil, let applications = guestApplicationsFolder() {
            let candidate = applications.deletingLastPathComponent().deletingLastPathComponent()
            if fm.fileExists(atPath: candidate.appending(path: "Documents", directoryHint: .isDirectory).path) {
                hostHome = candidate
            }
        }

        let zeusManifestExists: Bool = {
            guard let root = zeusRoot else { return false }
            let manifest = root
                .appending(path: "zContainer", directoryHint: .isDirectory)
                .appending(path: "Apps.json", directoryHint: .notDirectory)
            return fm.fileExists(atPath: manifest.path)
        }()

        let kind: HostKind
        if zeusManifestExists || hostBundleID == "app.reiko.zcontainer" {
            kind = .zContainer
        } else if hostBundleID == "com.kdt.livecontainer" {
            kind = .liveContainer
        } else if hostBundleID == Bundle.main.bundleIdentifier {
            kind = .standalone
        } else if hostHome != nil {
            kind = .liveContainer
        } else {
            kind = .standalone
        }

        let scheme: String
        switch kind {
        case .zContainer:
            scheme = "zcontainer"
        case .liveContainer:
            scheme = (hostScheme?.hasPrefix("livecontainer") == true) ? hostScheme! : "livecontainer"
        case .standalone:
            scheme = hostScheme ?? "livecontainer"
        }

        return ContainerHostInfo(
            kind: kind,
            scheme: scheme,
            hostHome: kind == .standalone ? nil : hostHome,
            isLiveProcess: isLiveProcess,
            hostBundleID: hostBundleID
        )
    }

    /// The host Applications folder reachable from the
    /// guest sandbox. Bounded walk up from Documents;
    /// nil when no readable folder with bundles exists
    /// (not running as a guest).
    private static func guestApplicationsFolder() -> URL? {
        let fm = FileManager.default
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        var candidates: [URL] = []
        var cursor: URL? = documents
        for _ in 0..<6 {
            guard let dir = cursor else { break }
            candidates.append(dir.appending(path: "Applications", directoryHint: .isDirectory))
            cursor = dir.deletingLastPathComponent()
        }
        for folder in candidates {
            guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            guard entries.contains(where: { $0.pathExtension == "app" }) else { continue }
            return folder
        }
        return nil
    }

    private static func resolveZeusGroupRoot() -> URL? {
        let fm = FileManager.default
        var firstContainer: URL?
        for candidate in zeusGroupCandidates() {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) else { continue }
            if firstContainer == nil { firstContainer = url }
            // Prefer the container the host actually
            // writes its manifest into: a wrong candidate
            // can resolve to an empty private container
            // while the shared one holds Apps.json.
            let manifest = url
                .appending(path: "zContainer", directoryHint: .isDirectory)
                .appending(path: "Apps.json", directoryHint: .notDirectory)
            if fm.fileExists(atPath: manifest.path) {
                return url
            }
        }
        return firstContainer
    }

    private static func zeusGroupCandidates() -> [String] {
        let base = "group.app.reiko.zeus"
        var candidates: [String] = []
        if let team = teamIdentifier() {
            candidates.append(base + "." + team)
        }
        candidates.append(base)
        return candidates
    }

    /// The signing team, read from the keychain
    /// access-group seed (the same fallback
    /// LiveContainer uses). Installers append the team
    /// to the requested app-group name, so the shared
    /// group is base + "." + team.
    private static func teamIdentifier() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "fluxgo-bundle-seed",
            kSecAttrService as String: "",
            kSecReturnAttributes as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            status = SecItemAdd(query as CFDictionary, &result)
        }
        guard status == errSecSuccess, let dict = result as? [String: Any] else { return nil }
        SecItemDelete(query as CFDictionary)
        guard let accessGroup = dict[kSecAttrAccessGroup as String] as? String else { return nil }
        return accessGroup.components(separatedBy: ".").first
    }
}

/// Reads package identity out of an IPA/APK (both zips)
/// without unzipping the whole file: central-directory
/// lookup + single-entry inflate. Fail-closed: any
/// structural surprise returns nil and the caller falls
/// back to the loopback install link, where the host
/// validates the package itself.
enum PackageInspector {
    struct IPAInfo {
        var bundleIdentifier: String?
        var name: String?
        var version: String?
        var build: String?
    }

    static func inspectIPA(_ fileURL: URL) -> IPAInfo? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let scan = scan(handle: handle) else { return nil }
        guard let entry = scan.infoPlist else { return nil }
        guard let data = extract(handle: handle, entry: entry) else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        let info = IPAInfo(
            bundleIdentifier: plist["CFBundleIdentifier"] as? String,
            name: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
            version: plist["CFBundleShortVersionString"] as? String,
            build: plist["CFBundleVersion"] as? String
        )
        return info.bundleIdentifier == nil && info.name == nil ? nil : info
    }

    /// An APK carries AndroidManifest.xml and no Payload/
    /// tree (the same test zContainer's install uses).
    static func isAPK(_ fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        guard let scan = scan(handle: handle) else { return false }
        return scan.hasAndroidManifest && !scan.hasPayloadPrefix
    }

    /// The package kind read from the file's content,
    /// never its name: downloads land under whatever
    /// name the link gave them (`com.jingdong.app.mall`,
    /// `….bin`), so the suffix cannot decide. An IPA
    /// carries Payload/<app>.app/Info.plist, an APK a
    /// root AndroidManifest.xml, an XAPK a bundle of
    /// .apk entries (base + splits) with no root
    /// manifest of its own. Anything else is nil.
    static func detectKind(_ fileURL: URL) -> InstallPackageKind? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let magic = read(handle, at: 0, count: 4), magic.count == 4,
              magic[0] == 0x50, magic[1] == 0x4B, magic[2] == 0x03, magic[3] == 0x04 else {
            return nil
        }
        guard let scan = scan(handle: handle) else { return nil }
        if scan.infoPlist != nil || scan.hasPayloadPrefix {
            return .ipa
        }
        if scan.hasAndroidManifest {
            return .apk
        }
        if scan.apkEntryCount > 0 {
            return .xapk
        }
        return nil
    }

    /// Extracts an XAPK's base APK (its largest .apk
    /// entry) to a temporary file the host installer
    /// can take; the host routes by content and has
    /// no XAPK entry of its own. Returns the temp
    /// file and how many split entries rode along.
    static func extractBaseAPK(from fileURL: URL) -> (url: URL, splits: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let scan = scan(handle: handle), let base = scan.largestAPKEntry else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "FluxGoXAPK-" + UUID().uuidString, directoryHint: .isDirectory)
        let out = dir.appending(path: "base.apk", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: out.path, contents: nil),
                  let writer = try? FileHandle(forWritingTo: out) else {
                try? FileManager.default.removeItem(at: dir)
                return nil
            }
            defer { try? writer.close() }
            guard extractStreaming(handle: handle, entry: base, to: writer) else {
                try? FileManager.default.removeItem(at: dir)
                return nil
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
        return (out, max(0, scan.apkEntryCount - 1))
    }

    /// Streams one zip entry to `writer` in chunks, so
    /// a several-hundred-MB base APK never sits in
    /// memory whole. Stored and deflated entries only;
    /// anything else fails closed.
    private static func extractStreaming(handle: FileHandle, entry: ZipEntry, to writer: FileHandle) -> Bool {
        guard entry.compressedSize > 0, entry.uncompressedSize > 0,
              entry.uncompressedSize <= 4 * 1024 * 1024 * 1024,
              let header = read(handle, at: entry.localHeaderOffset, count: 30),
              u32(header, 0) == 0x0403_4b50,
              let nameLen = u16(header, 26),
              let extraLen = u16(header, 28) else {
            return false
        }
        var offset = entry.localHeaderOffset + 30 + Int64(nameLen) + Int64(extraLen)
        var remaining = entry.compressedSize
        var written: Int64 = 0
        func write(_ data: Data) -> Bool {
            do {
                try writer.write(contentsOf: data)
                written += Int64(data.count)
                return true
            } catch {
                return false
            }
        }
        switch entry.method {
        case 0:
            while remaining > 0 {
                let take = Int(min(remaining, 1024 * 1024))
                guard let chunk = read(handle, at: offset, count: take), chunk.count == take else { return false }
                guard write(chunk) else { return false }
                offset += Int64(take)
                remaining -= Int64(take)
            }
        case 8:
            var scratchDst: UInt8 = 0
            var scratchSrc: UInt8 = 0
            var stream = compression_stream(dst_ptr: &scratchDst, dst_size: 0, src_ptr: &scratchSrc, src_size: 0, state: nil)
            guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                return false
            }
            defer { compression_stream_destroy(&stream) }
            var pending = Data()
            var outBuffer = Data(count: 1024 * 1024)
            var finished = false
            while !finished {
                if pending.isEmpty, remaining > 0 {
                    let take = Int(min(remaining, 1024 * 1024))
                    guard let chunk = read(handle, at: offset, count: take), chunk.count == take else { return false }
                    pending = chunk
                    offset += Int64(take)
                    remaining -= Int64(take)
                }
                let finalize = remaining == 0
                let inCount = pending.count
                let outCapacity = outBuffer.count
                var emptyByte: UInt8 = 0
                let status: compression_status = pending.withUnsafeBytes { src in
                    stream.src_ptr = src.baseAddress?.assumingMemoryBound(to: UInt8.self) ?? UnsafePointer(&emptyByte)
                    stream.src_size = inCount
                    return outBuffer.withUnsafeMutableBytes { dst in
                        stream.dst_ptr = dst.baseAddress!.assumingMemoryBound(to: UInt8.self)
                        stream.dst_size = outCapacity
                        return compression_stream_process(&stream, finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                    }
                }
                let consumed = inCount - stream.src_size
                pending = Data(pending.dropFirst(consumed))
                let produced = outCapacity - stream.dst_size
                if produced > 0 {
                    guard write(outBuffer.prefix(produced)) else { return false }
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0, consumed == 0, pending.isEmpty, remaining == 0 { return false }
                case COMPRESSION_STATUS_END:
                    finished = true
                default:
                    return false
                }
            }
        default:
            return false
        }
        return written == entry.uncompressedSize
    }

    private struct ZipEntry {
        var method: UInt16
        var compressedSize: Int64
        var uncompressedSize: Int64
        var localHeaderOffset: Int64
    }

    private struct Scan {
        var infoPlist: ZipEntry?
        var hasAndroidManifest = false
        var hasPayloadPrefix = false
        var apkEntryCount = 0
        var largestAPKEntry: ZipEntry?
    }

    private static func read(_ handle: FileHandle, at offset: Int64, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> Int? {
        guard offset + 2 <= data.count else { return nil }
        return Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> Int64? {
        guard offset + 4 <= data.count else { return nil }
        return Int64(data[offset])
            | (Int64(data[offset + 1]) << 8)
            | (Int64(data[offset + 2]) << 16)
            | (Int64(data[offset + 3]) << 24)
    }

    private static func scan(handle: FileHandle) -> Scan? {
        guard let rawSize = try? handle.seekToEnd() else { return nil }
        let fileSize = Int64(rawSize)
        guard fileSize > 22 else { return nil }
        let tailCount = Int(min(fileSize, 65_557))
        guard let tail = read(handle, at: fileSize - Int64(tailCount), count: tailCount) else { return nil }
        var eocdOffset: Int?
        var i = tail.count - 22
        while i >= 0 {
            if u32(tail, i) == 0x0605_4b50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset,
              let entryCount = u16(tail, eocd + 10),
              let cdSize = u32(tail, eocd + 12),
              let cdOffset = u32(tail, eocd + 16),
              cdOffset != 0xFFFF_FFFF, cdSize > 0, cdSize <= 64 * 1024 * 1024,
              let directory = read(handle, at: cdOffset, count: Int(cdSize)) else {
            return nil
        }
        var result = Scan()
        var cursor = 0
        var scanned = 0
        while cursor + 46 <= directory.count, scanned < entryCount, scanned < 50_000 {
            guard u32(directory, cursor) == 0x0201_4b50,
                  let method = u16(directory, cursor + 10),
                  let compressed = u32(directory, cursor + 20),
                  let uncompressed = u32(directory, cursor + 24),
                  let nameLen = u16(directory, cursor + 28),
                  let extraLen = u16(directory, cursor + 30),
                  let commentLen = u16(directory, cursor + 32),
                  let localOffset = u32(directory, cursor + 42) else {
                return nil
            }
            let nameStart = cursor + 46
            guard nameStart + nameLen <= directory.count else { return nil }
            let name = String(decoding: directory[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            if name == "AndroidManifest.xml" {
                result.hasAndroidManifest = true
            }
            if name.hasPrefix("Payload/") {
                result.hasPayloadPrefix = true
            }
            if name.lowercased().hasSuffix(".apk") {
                result.apkEntryCount += 1
                let entry = ZipEntry(
                    method: UInt16(method),
                    compressedSize: compressed,
                    uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset
                )
                if result.largestAPKEntry == nil || uncompressed > (result.largestAPKEntry?.uncompressedSize ?? 0) {
                    result.largestAPKEntry = entry
                }
            }
            let parts = name.split(separator: "/")
            if parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" {
                result.infoPlist = ZipEntry(
                    method: UInt16(method),
                    compressedSize: compressed,
                    uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset
                )
            }
            cursor = nameStart + nameLen + extraLen + commentLen
            scanned += 1
        }
        return result
    }

    private static func extract(handle: FileHandle, entry: ZipEntry) -> Data? {
        guard entry.uncompressedSize > 0, entry.uncompressedSize <= 16 * 1024 * 1024,
              entry.compressedSize > 0, entry.compressedSize <= 16 * 1024 * 1024,
              let header = read(handle, at: entry.localHeaderOffset, count: 30),
              u32(header, 0) == 0x0403_4b50,
              let nameLen = u16(header, 26),
              let extraLen = u16(header, 28) else {
            return nil
        }
        let dataOffset = entry.localHeaderOffset + 30 + Int64(nameLen) + Int64(extraLen)
        guard let compressed = read(handle, at: dataOffset, count: Int(entry.compressedSize)),
              compressed.count == Int(entry.compressedSize) else {
            return nil
        }
        switch entry.method {
        case 0:
            return compressed
        case 8:
            var output = Data(count: Int(entry.uncompressedSize))
            let written = output.withUnsafeMutableBytes { dst -> Int in
                compressed.withUnsafeBytes { src -> Int in
                    compression_decode_buffer(
                        dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        Int(entry.uncompressedSize),
                        src.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard written == Int(entry.uncompressedSize) else { return nil }
            return output
        default:
            return nil
        }
    }
}

/// Hands a downloaded IPA/APK to the hosting container's
/// own install entry. Never touches signing: zContainer
/// installs through its Zeus request channel (the same
/// channel SourceBox uses), LiveContainer through its
/// `<scheme>://install?url=` entry with SourceBox's
/// channel order (loopback, origin URL, host staging).
@MainActor
enum ContainerInstaller {
    private static var localServer: InstallFileServer?

    static func install(fileURL: URL, kind: InstallPackageKind, originURL: URL?) async -> InstallOutcome {
        // Content decides, not the name the download
        // landed under: a package called `….mall` or
        // `….bin` still installs as what it is, and a
        // misnamed file never goes down the wrong route.
        let kind = PackageInspector.detectKind(fileURL) ?? kind
        if let problem = verify(fileURL: fileURL, kind: kind) {
            return .failed(problem)
        }
        // An XAPK travels as its base APK: the host
        // installer routes IPA/APK by content and has
        // no XAPK entry, so the bundle is unpacked
        // here and the base goes over the same channel
        // a plain APK uses.
        var dispatchURL = fileURL
        var dispatchKind = kind
        var tempDir: URL?
        if kind == .xapk {
            guard let extracted = PackageInspector.extractBaseAPK(from: fileURL) else {
                return .failed("这个 XAPK 不完整，请重新下载")
            }
            dispatchURL = extracted.url
            dispatchKind = .apk
            tempDir = extracted.url.deletingLastPathComponent()
            FluxLog.write("install xapk: base extracted splits=\(extracted.splits)")
            if let problem = verify(fileURL: dispatchURL, kind: .apk) {
                try? FileManager.default.removeItem(at: tempDir!)
                return .failed(problem)
            }
        }
        defer {
            if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        }
        switch ContainerHost.info.kind {
        case .zContainer:
            return await installViaZContainer(fileURL: dispatchURL, kind: dispatchKind)
        case .liveContainer:
            return await installViaLiveContainer(fileURL: dispatchURL, originURL: originURL)
        case .standalone:
            return .failed("当前不在容器内运行，无法直接安装，请用分享发送")
        }
    }

    private static var appIsActive: Bool {
        UIApplication.shared.applicationState == .active
    }

    /// Package sanity before hand-off: present, plausibly
    /// sized, a zip. An IPA whose identity cannot be read
    /// still goes through the loopback link, where the
    /// host validates it; an APK without a manifest is
    /// rejected here instead of failing inside the host.
    private static func verify(fileURL: URL, kind: InstallPackageKind) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return "文件已不存在，可能已被删除，请重新下载"
        }
        let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 10_240 else { return "安装包不完整，请重新下载" }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return "安装包读取失败，请重新下载"
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 4)) ?? nil
        guard let header, header.count == 4,
              header[0] == 0x50, header[1] == 0x4B, header[2] == 0x03, header[3] == 0x04 else {
            return "安装包损坏（不是有效的安装包），请重新下载"
        }
        if kind == .apk, !PackageInspector.isAPK(fileURL) {
            return "这个 APK 不完整，请重新下载"
        }
        if kind == .xapk, PackageInspector.detectKind(fileURL) != .xapk {
            return "这个 XAPK 不完整，请重新下载"
        }
        return nil
    }

    // MARK: zContainer

    private static func installViaZContainer(fileURL: URL, kind: InstallPackageKind) async -> InstallOutcome {
        if kind == .ipa,
           let info = PackageInspector.inspectIPA(fileURL),
           let bundleID = info.bundleIdentifier,
           isValidBundleIdentifier(bundleID),
           let outcome = await dispatchViaZeus(
               fileURL: fileURL,
               bundleID: bundleID,
               name: info.name ?? fileURL.deletingPathExtension().lastPathComponent
           ) {
            return outcome
        }
        // APKs and IPAs whose identity could not be read
        // go through the host install link: zContainer
        // downloads from loopback and its installer tells
        // IPA from APK by content.
        return await dispatchViaLocalServer(fileURL: fileURL, kind: kind, scheme: "zcontainer", hostName: "zContainer")
    }

    private struct ZeusRequestPayload: Encodable {
        var format: Int
        var id: String
        var kind: String
        var createdAt: Date
        var payload: String
        var bundleIdentifier: String?
        var name: String?
        var replacesFolder: String?
        var size: Int64?
        var sha256: String?
        /// The person already tapped 安装 in FluxGo, so
        /// the host skips its replace confirmation and
        /// closes a running copy before the swap (the
        /// same flags SourceBox sends).
        var silent: Bool
        var terminateRunning: Bool
    }

    /// Writes a Zeus app request (payload copy + SHA-256)
    /// into the shared group and opens the host link.
    /// Returns nil when the group is unreachable or the
    /// request cannot be written, so the caller falls
    /// back to the loopback install link.
    private static func dispatchViaZeus(fileURL: URL, bundleID: String, name: String) async -> InstallOutcome? {
        guard let root = ContainerHost.zeusRoot else { return nil }
        let fm = FileManager.default
        let requestID = UUID()
        let requestsRoot = root
            .appending(path: "Zeus", directoryHint: .isDirectory)
            .appending(path: "Requests", directoryHint: .isDirectory)
        let staging = requestsRoot.appending(path: ".staging-" + requestID.uuidString, directoryHint: .isDirectory)
        let final = requestsRoot.appending(path: requestID.uuidString, directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let payload = staging.appending(path: "app.ipa", directoryHint: .notDirectory)
            try fm.copyItem(at: fileURL, to: payload)
            let attrs = try fm.attributesOfItem(atPath: payload.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0, size <= 8 * 1024 * 1024 * 1024 else {
                try? fm.removeItem(at: staging)
                return nil
            }
            let hash = try sha256(of: payload)
            let request = ZeusRequestPayload(
                format: 1,
                id: requestID.uuidString,
                kind: "app",
                createdAt: Date(),
                payload: "app.ipa",
                bundleIdentifier: bundleID,
                name: String(name.prefix(512)),
                replacesFolder: nil,
                size: size,
                sha256: hash,
                silent: true,
                terminateRunning: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(request)
            try data.write(to: staging.appending(path: "request.json", directoryHint: .notDirectory), options: [.atomic])
            try fm.moveItem(at: staging, to: final)
        } catch {
            try? fm.removeItem(at: staging)
            FluxLog.write("install zeus write failed: \(error.localizedDescription)")
            return nil
        }
        // The request is durably written. Opening the
        // host link brings zContainer forward to run it;
        // if the open fails, zContainer's foreground
        // rescan still picks the request up.
        guard appIsActive, let url = URL(string: "zcontainer://zeus-request?id=\(requestID.uuidString)") else {
            return .sent("安装请求已发送，打开 zContainer 后会自动继续安装", log: "zeus deferred id=\(requestID.uuidString)")
        }
        var opened = await UIApplication.shared.open(url)
        if !opened {
            try? await Task.sleep(for: .milliseconds(800))
            opened = await UIApplication.shared.open(url)
        }
        return opened
            ? .sent("已发送到 zContainer，等待安装确认", log: "zeus sent id=\(requestID.uuidString) bid=\(bundleID)")
            : .sent("安装请求已发送，打开 zContainer 后会自动继续安装", log: "zeus deferred id=\(requestID.uuidString)")
    }

    private static func isValidBundleIdentifier(_ string: String) -> Bool {
        let bytes = string.utf8
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-".utf8)
        return (1...255).contains(bytes.count)
            && bytes.first != UInt8(ascii: ".")
            && bytes.allSatisfy(allowed.contains)
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: LiveContainer

    /// LC's install entry is `<scheme>://install?url=<url>`:
    /// the host UI downloads (http) or reads (file) the
    /// IPA and runs its own install. LiveProcess guests
    /// reach it directly (loopback first, then the
    /// origin URL, then host staging); classic guests
    /// share the host process, so the IPA is staged in
    /// host Documents/FluxGoStaging and the guest
    /// switches to the host UI for the file-import pick.
    private static func installViaLiveContainer(fileURL: URL, originURL: URL?) async -> InstallOutcome {
        let host = ContainerHost.info
        guard let hostHome = host.hostHome else {
            return await dispatchViaLocalServer(fileURL: fileURL, kind: .ipa, scheme: host.scheme, hostName: "LiveContainer")
        }
        if host.isLiveProcess {
            if let outcome = await openHostInstallLink(fileURL: fileURL, host: host) {
                return outcome
            }
            if let originURL, originURL.scheme == "http" || originURL.scheme == "https",
               let outcome = await openInstallLink(urlString: originURL.absoluteString, host: host) {
                return outcome
            }
            if let staged = stageIPAForHost(fileURL: fileURL, hostHome: hostHome),
               let outcome = await openInstallLink(urlString: staged.url.absoluteString, host: host) {
                return outcome
            }
            return .failed("未能把安装包交给 LiveContainer，请重试，或用分享发送")
        }
        guard let staged = stageIPAForHost(fileURL: fileURL, hostHome: hostHome) else {
            return .failed("未能把安装包交给 LiveContainer，请重试，或用分享发送")
        }
        var components = URLComponents()
        components.scheme = host.scheme
        components.host = "livecontainer-launch"
        components.queryItems = [URLQueryItem(name: "bundle-name", value: "ui")]
        guard let url = components.url else {
            return .failed("安装链接生成失败")
        }
        let opened = await UIApplication.shared.open(url)
        return opened
            ? .sent("已交给 LiveContainer：请在 LiveContainer 界面点左上角 + → 从文件安装，选择 FluxGoStaging 里的 \(staged.fileName)", log: "lc classic staged \(staged.fileName)")
            : .failed("安装包已放到 LiveContainer 的 FluxGoStaging 文件夹，请在 LiveContainer 界面点左上角 + → 从文件安装，选择 \(staged.fileName)")
    }

    /// Opens `<scheme>://install?url=<urlString>` on the
    /// host. Presented UI is dismissed first and the
    /// open delayed ~400ms so the host's install
    /// confirmation is not swallowed by a still
    /// presenting sheet. Nil when the link could not be
    /// built or opened, so the caller tries the next
    /// channel.
    private static func openInstallLink(urlString: String, host: ContainerHostInfo) async -> InstallOutcome? {
        guard appIsActive else { return nil }
        var components = URLComponents()
        components.scheme = host.scheme
        components.host = "install"
        // Fully encode the payload URL: an origin URL can
        // carry its own ?a=1&b=2 query, which must survive
        // as one query value on the host side.
        let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? urlString
        components.percentEncodedQuery = "url=\(encoded)"
        guard let url = components.url else { return nil }
        dismissPresentedUI()
        try? await Task.sleep(for: .milliseconds(400))
        let opened = await UIApplication.shared.open(url)
        guard opened else { return nil }
        return .sent("已发送到 LiveContainer 安装，等待确认", log: "lc install link opened")
    }

    /// LiveProcess channel A: serve the IPA on loopback
    /// and point the host install entry at it. The
    /// server stays up until the host fetched the file
    /// or the timeout passes.
    private static func openHostInstallLink(fileURL: URL, host: ContainerHostInfo) async -> InstallOutcome? {
        let server = InstallFileServer(fileURL: fileURL, path: "/app.ipa")
        localServer = server
        do {
            let port = try await server.start()
            guard let outcome = await openInstallLink(urlString: "http://127.0.0.1:\(port)/app.ipa", host: host) else {
                server.stop()
                if localServer === server { localServer = nil }
                return nil
            }
            Task { @MainActor in
                await server.waitUntilServedOrTimeout(seconds: 300)
                server.stop()
                if ContainerInstaller.localServer === server { ContainerInstaller.localServer = nil }
            }
            return outcome
        } catch {
            FluxLog.write("install loopback start failed: \(error.localizedDescription)")
            if localServer === server { localServer = nil }
            return nil
        }
    }

    private static func dismissPresentedUI() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for window in scene.windows where window.isKeyWindow {
                window.rootViewController?.dismiss(animated: false)
            }
        }
    }

    /// Copies the IPA into the host's
    /// Documents/FluxGoStaging under a stable name.
    /// LC's file import reads it from there.
    /// Documents/Inbox is never used: it is the system
    /// delivery directory and file creation there
    /// fails. Staged files are kept 24h, then swept.
    private static func stageIPAForHost(fileURL: URL, hostHome: URL) -> (url: URL, fileName: String)? {
        let fm = FileManager.default
        let stagingDir = hostHome
            .appending(path: "Documents", directoryHint: .isDirectory)
            .appending(path: "FluxGoStaging", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            sweepStagedIPAs(in: stagingDir)
            let info = PackageInspector.inspectIPA(fileURL)
            let rawName: String
            if let bid = info?.bundleIdentifier {
                rawName = (info?.version).map { "\(bid)-\($0).ipa" } ?? "\(bid).ipa"
            } else {
                rawName = fileURL.lastPathComponent
            }
            let fileName = String(rawName.map { ch -> Character in
                (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_") ? ch : "-"
            })
            let staging = stagingDir.appending(path: ".fluxgo-staging-\(UUID().uuidString).ipa", directoryHint: .notDirectory)
            try fm.copyItem(at: fileURL, to: staging)
            let sourceSize = (try fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value
            let stagedSize = (try fm.attributesOfItem(atPath: staging.path)[.size] as? NSNumber)?.int64Value
            guard let sourceSize, sourceSize == stagedSize, sourceSize > 0 else {
                try? fm.removeItem(at: staging)
                return nil
            }
            let final = stagingDir.appending(path: fileName, directoryHint: .notDirectory)
            try? fm.removeItem(at: final)
            try fm.moveItem(at: staging, to: final)
            return (final, fileName)
        } catch {
            FluxLog.write("install lc staging failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func sweepStagedIPAs(in dir: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for entry in entries.prefix(200) where entry.pathExtension == "ipa" {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            if let modified, modified < cutoff {
                try? fm.removeItem(at: entry)
            }
        }
    }

    // MARK: Loopback install link

    /// Serves the package on loopback and opens the
    /// host install link at it with silent=1 (the
    /// person already tapped 安装 in FluxGo). Used for
    /// zContainer APKs and as the fallback when the
    /// Zeus channel is unavailable.
    private static func dispatchViaLocalServer(fileURL: URL, kind: InstallPackageKind, scheme: String, hostName: String) async -> InstallOutcome {
        guard appIsActive else {
            return .failed("请回到 FluxGo 前台再点安装")
        }
        let path: String
        switch kind {
        case .apk: path = "/app.apk"
        case .xapk: path = "/app.xapk"
        case .ipa: path = "/app.ipa"
        }
        localServer?.stop()
        let server = InstallFileServer(fileURL: fileURL, path: path)
        localServer = server
        // Opening the host link backgrounds FluxGo; a
        // background assertion keeps the serving
        // process alive until the host has the file.
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "FluxGoInstallServe") {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        func endBackgroundTask() {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        do {
            let port = try await server.start()
            var components = URLComponents()
            components.scheme = scheme
            components.host = "install"
            let loopback = "http://127.0.0.1:\(port)\(path)"
            let encoded = loopback.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? loopback
            components.percentEncodedQuery = "url=\(encoded)&silent=1"
            guard let url = components.url else {
                server.stop()
                if localServer === server { localServer = nil }
                endBackgroundTask()
                return .failed("安装链接生成失败")
            }
            let opened = await UIApplication.shared.open(url)
            guard opened else {
                server.stop()
                if localServer === server { localServer = nil }
                endBackgroundTask()
                return .failed("未能打开 \(hostName)，请确认容器可打开后重试，或用分享发送")
            }
            Task { @MainActor in
                await server.waitUntilServedOrTimeout(seconds: 600)
                server.stop()
                if ContainerInstaller.localServer === server { ContainerInstaller.localServer = nil }
                endBackgroundTask()
            }
            return .sent("已发送到 \(hostName) 安装，等待确认", log: "loopback sent scheme=\(scheme) kind=\(kind.rawValue)")
        } catch {
            if localServer === server { localServer = nil }
            endBackgroundTask()
            return .failed("本地派发服务启动失败：\(error.localizedDescription)")
        }
    }
}

/// Loopback file server for one install dispatch:
/// serves exactly one path with real HTTP semantics
/// — Range requests answered 206 with Content-Range,
/// HEAD answered headers-only, keep-alive honoured —
/// because the host downloads through the shared
/// multi-connection engine, whose first request is a
/// Range probe and whose workers fetch chunks in
/// parallel. A server that ignores Range and closes
/// after one body leaves the engine with a truncated
/// package, which the host then rejects as not an
/// IPA/APK. Serving continues until the whole file
/// has been delivered and connections drain (plus a
/// short grace for stragglers), or the timeout.
final class InstallFileServer: @unchecked Sendable {
    private let fileURL: URL
    private let path: String
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.jonny.fluxgo.installserver")
    private var servedContinuation: CheckedContinuation<Void, Never>?
    private var deliveredTail = false
    private var activeConnections = 0
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var lastActivity = Date()
    private let stateLock = NSLock()

    init(fileURL: URL, path: String) {
        self.fileURL = fileURL
        self.path = path
    }

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func waitUntilServedOrTimeout(seconds: TimeInterval) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            stateLock.lock()
            let done = deliveredTail && activeConnections == 0
                && Date().timeIntervalSince(lastActivity) > 3
            stateLock.unlock()
            if done { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        stateLock.lock()
        let open = Array(connections.values)
        connections.removeAll()
        stateLock.unlock()
        for connection in open { connection.cancel() }
    }

    private func touch() {
        stateLock.lock()
        lastActivity = Date()
        stateLock.unlock()
    }

    private func handle(_ connection: NWConnection) {
        stateLock.lock()
        activeConnections += 1
        connections[ObjectIdentifier(connection)] = connection
        lastActivity = Date()
        stateLock.unlock()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.connectionEnded(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func connectionEnded(_ connection: NWConnection) {
        stateLock.lock()
        if connections.removeValue(forKey: ObjectIdentifier(connection)) != nil {
            activeConnections = max(0, activeConnections - 1)
        }
        lastActivity = Date()
        stateLock.unlock()
    }

    /// Reads one request head (requests here carry no
    /// body), answers it, and loops for the next on
    /// keep-alive connections.
    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            guard error == nil, let data, !data.isEmpty else {
                connection.cancel()
                self.connectionEnded(connection)
                return
            }
            var buffer = buffer
            buffer.append(data)
            guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > 65_536 || isComplete {
                    connection.cancel()
                    self.connectionEnded(connection)
                    return
                }
                self.receiveRequest(on: connection, buffer: buffer)
                return
            }
            let head = String(decoding: buffer[..<headEnd.lowerBound], as: UTF8.self)
            self.respond(head: head, on: connection)
        }
    }

    private func respond(head: String, on connection: NWConnection) {
        touch()
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.first ?? ""
        let parts = requestLine.split(separator: " ")
        let method = parts.first.map(String.init) ?? ""
        let target = parts.count > 1 ? String(parts[1]) : ""
        var rangeHeader: String?
        var wantsClose = requestLine.contains("HTTP/1.0")
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("range:") {
                rangeHeader = line.dropFirst("range:".count).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("connection:") {
                if lower.contains("close") { wantsClose = true }
                if lower.contains("keep-alive") { wantsClose = false }
            }
        }
        guard target == path || target.hasPrefix(path + "?") else {
            send(status: "404 Not Found", headers: [], body: nil, on: connection, close: true)
            return
        }
        guard method == "GET" || method == "HEAD" else {
            send(status: "405 Method Not Allowed", headers: [], body: nil, on: connection, close: true)
            return
        }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0 else {
            send(status: "500 Internal Server Error", headers: [], body: nil, on: connection, close: true)
            return
        }
        var start: Int64 = 0
        var end: Int64 = size - 1
        var partial = false
        if let rangeHeader, let range = Self.parseRange(rangeHeader, total: size) {
            start = range.0
            end = range.1
            partial = true
        } else if rangeHeader != nil {
            send(
                status: "416 Range Not Satisfiable",
                headers: ["Content-Range: bytes */\(size)"],
                body: nil, on: connection, close: wantsClose
            )
            return
        }
        let length = end - start + 1
        var headers = [
            "Content-Type: application/octet-stream",
            "Content-Length: \(length)",
            "Accept-Ranges: bytes",
        ]
        if partial {
            headers.append("Content-Range: bytes \(start)-\(end)/\(size)")
        }
        let status = partial ? "206 Partial Content" : "200 OK"
        if method == "HEAD" {
            send(status: status, headers: headers, body: nil, on: connection, close: wantsClose, afterSend: { [weak self] in
                self?.afterResponse(on: connection, close: wantsClose, deliveredTail: false)
            })
            return
        }
        send(status: status, headers: headers, body: nil, on: connection, close: false, afterSend: { [weak self] in
            self?.sendRange(start: start, end: end, total: size, on: connection, close: wantsClose)
        })
    }

    private static func parseRange(_ header: String, total: Int64) -> (Int64, Int64)? {
        guard header.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = header.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
        let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        let first = bounds[0].trimmingCharacters(in: .whitespaces)
        let second = bounds[1].trimmingCharacters(in: .whitespaces)
        if first.isEmpty {
            guard let suffix = Int64(second), suffix > 0 else { return nil }
            return (max(0, total - suffix), total - 1)
        }
        guard let start = Int64(first), start >= 0, start < total else { return nil }
        if second.isEmpty { return (start, total - 1) }
        guard let end = Int64(second), end >= start else { return nil }
        return (start, min(end, total - 1))
    }

    private func send(status: String, headers: [String], body: Data?, on connection: NWConnection, close: Bool, afterSend: (() -> Void)? = nil) {
        var head = "HTTP/1.1 \(status)\r\n"
        for header in headers { head += header + "\r\n" }
        head += "Connection: \(close ? "close" : "keep-alive")\r\n\r\n"
        var payload = Data(head.utf8)
        if let body { payload.append(body) }
        connection.send(content: payload, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                connection.cancel()
                self?.connectionEnded(connection)
                return
            }
            if let afterSend {
                afterSend()
            } else if close {
                connection.cancel()
                self?.connectionEnded(connection)
            } else {
                self?.receiveRequest(on: connection, buffer: Data())
            }
        })
    }

    private func sendRange(start: Int64, end: Int64, total: Int64, on connection: NWConnection, close: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            connection.cancel()
            connectionEnded(connection)
            return
        }
        do {
            try handle.seek(toOffset: UInt64(start))
        } catch {
            try? handle.close()
            connection.cancel()
            connectionEnded(connection)
            return
        }
        sendChunks(handle: handle, remaining: end - start + 1, on: connection) { [weak self] ok in
            try? handle.close()
            guard let self else { return }
            self.afterResponse(on: connection, close: close, deliveredTail: ok && end == total - 1)
        }
    }

    private func sendChunks(handle: FileHandle, remaining: Int64, on connection: NWConnection, done: @escaping (Bool) -> Void) {
        guard remaining > 0 else {
            done(true)
            return
        }
        let take = Int(min(remaining, 256 * 1024))
        guard let chunk = try? handle.read(upToCount: take), chunk.count == take else {
            done(false)
            return
        }
        touch()
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                done(false)
                return
            }
            self?.sendChunks(handle: handle, remaining: remaining - Int64(take), on: connection, done: done)
        })
    }

    private func afterResponse(on connection: NWConnection, close: Bool, deliveredTail: Bool) {
        stateLock.lock()
        if deliveredTail { self.deliveredTail = true }
        lastActivity = Date()
        stateLock.unlock()
        if close {
            connection.cancel()
            connectionEnded(connection)
        } else {
            receiveRequest(on: connection, buffer: Data())
        }
    }
}


// MARK: - Package icons

/// Real app icons for installer packages (APK / IPA /
/// EXE / XAPK), read out of the package itself: APK
/// icon resources resolved through the binary manifest
/// and resources.arsc, IPA AppIcon files from the app
/// bundle, EXE icon resources from the PE resource
/// tree. Anything unparsable returns nil and the row
/// keeps the format badge. Results cache in memory and
/// on disk (keyed by path + size + mtime) so scrolling
/// never re-parses a package; parsing runs on a
/// utility queue, bounded at every step (entry counts,
/// extract sizes) so a malformed package fails closed.
enum PackageIconLoader {
    private static let queue = DispatchQueue(label: "fluxgo.packageicon", qos: .utility)
    private static var memoryCache: [String: UIImage] = [:]
    private static var missCache: Set<String> = []

    /// Cheap magic check so only plausible packages
    /// (zip-based installers, PE executables) enter
    /// the parse queue; content, not the suffix.
    static func mightBePackage(_ fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        guard let magic = (try? handle.read(upToCount: 4)) ?? nil, magic.count >= 2 else { return false }
        if magic[0] == 0x4D, magic[1] == 0x5A { return true } // MZ
        return magic.count == 4 && magic[0] == 0x50 && magic[1] == 0x4B && magic[2] == 0x03 && magic[3] == 0x04
    }

    static func icon(for fileURL: URL) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: load(fileURL))
            }
        }
    }

    private static func load(_ fileURL: URL) -> UIImage? {
        guard let key = cacheKey(for: fileURL) else { return nil }
        if let hit = memoryCache[key] { return hit }
        if missCache.contains(key) { return nil }
        if let disk = diskImage(forKey: key) {
            memoryCache[key] = disk
            return disk
        }
        if diskMiss(forKey: key) {
            missCache.insert(key)
            return nil
        }
        let image = extract(fileURL)
        if let image {
            memoryCache[key] = image
            storeDisk(image, forKey: key)
        } else {
            missCache.insert(key)
            storeDiskMiss(forKey: key)
        }
        return image
    }

    private static func extract(_ fileURL: URL) -> UIImage? {
        // Content decides the extractor: a package
        // named `….mall` or `….bin` still shows its
        // own icon.
        if let handle = try? FileHandle(forReadingFrom: fileURL) {
            let magic = (try? handle.read(upToCount: 2)) ?? nil
            try? handle.close()
            if let magic, magic.count == 2, magic[0] == 0x4D, magic[1] == 0x5A {
                return PEIconExtractor.icon(fileURL)
            }
        }
        switch PackageInspector.detectKind(fileURL) {
        case .apk:
            return APKIconExtractor.icon(fileURL)
        case .xapk:
            return APKIconExtractor.xapkIcon(fileURL)
        case .ipa:
            return IPAIconExtractor.icon(fileURL)
        case nil:
            return nil
        }
    }

    // MARK: Cache

    private static func cacheKey(for fileURL: URL) -> String? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? NSNumber,
              let mtime = attrs[.modificationDate] as? Date else {
            return nil
        }
        let raw = "\(fileURL.path)|\(size.int64Value)|\(Int(mtime.timeIntervalSince1970))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static var cacheDirectory: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appending(path: "PackageIcons", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func diskImage(forKey key: String) -> UIImage? {
        guard let dir = cacheDirectory else { return nil }
        let url = dir.appending(path: key + ".png", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private static func diskMiss(forKey key: String) -> Bool {
        guard let dir = cacheDirectory else { return false }
        let url = dir.appending(path: key + ".miss", directoryHint: .notDirectory)
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func storeDisk(_ image: UIImage, forKey key: String) {
        guard let dir = cacheDirectory, let data = image.pngData() else { return }
        let url = dir.appending(path: key + ".png", directoryHint: .notDirectory)
        try? data.write(to: url, options: .atomic)
    }

    private static func storeDiskMiss(forKey key: String) {
        guard let dir = cacheDirectory else { return }
        let url = dir.appending(path: key + ".miss", directoryHint: .notDirectory)
        try? Data().write(to: url, options: .atomic)
    }
}

/// Minimal read-only zip access for icon extraction:
/// central-directory listing plus single-entry inflate,
/// ZIP64 aware, every size bounded. Fail-closed: any
/// structural surprise makes the whole reader nil.
final class PackageZipReader {
    struct Entry {
        var method: UInt16
        var compressedSize: Int64
        var uncompressedSize: Int64
        var localHeaderOffset: Int64
    }

    private let handle: FileHandle
    private(set) var entries: [String: Entry] = [:]
    private(set) var orderedNames: [String] = []

    init?(_ fileURL: URL) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        self.handle = handle
        guard parseCentralDirectory() else {
            try? handle.close()
            return nil
        }
    }

    deinit { try? handle.close() }

    func data(for name: String, cap: Int64 = 32 * 1024 * 1024) -> Data? {
        guard let entry = entries[name] else { return nil }
        return extract(entry, cap: cap)
    }

    private func read(at offset: Int64, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(offset))
            let data = try handle.read(upToCount: count)
            return data?.count == count ? data : nil
        } catch {
            return nil
        }
    }

    private func parseCentralDirectory() -> Bool {
        guard let rawSize = try? handle.seekToEnd() else { return false }
        let fileSize = Int64(rawSize)
        guard fileSize > 22 else { return false }
        let tailCount = Int(min(fileSize, 65_557))
        guard let tail = read(at: fileSize - Int64(tailCount), count: tailCount) else { return false }
        let tailBytes = [UInt8](tail)
        var eocd: Int?
        var i = tailBytes.count - 22
        while i >= 0 {
            if Self.u32(tailBytes, i) == 0x0605_4b50 {
                eocd = i
                break
            }
            i -= 1
        }
        guard let eocdIndex = eocd,
              let entryCount16 = Self.u16(tailBytes, eocdIndex + 10),
              var cdSize = Self.u32(tailBytes, eocdIndex + 12),
              var cdOffset = Self.u32(tailBytes, eocdIndex + 16) else {
            return false
        }
        var entryCount = Int64(entryCount16)
        if cdOffset == 0xFFFF_FFFF || cdSize == 0xFFFF_FFFF || entryCount == 0xFFFF {
            // ZIP64: locator sits 20 bytes before the EOCD.
            let locatorIndex = eocdIndex - 20
            guard locatorIndex >= 0,
                  Self.u32(tailBytes, locatorIndex) == 0x0706_4b50,
                  let zip64Offset = Self.u64(tailBytes, locatorIndex + 8),
                  let zip64 = read(at: zip64Offset, count: 56) else {
                return false
            }
            let z = [UInt8](zip64)
            guard Self.u32(z, 0) == 0x0606_4b50,
                  let total = Self.u64(z, 32),
                  let size64 = Self.u64(z, 40),
                  let offset64 = Self.u64(z, 48) else {
                return false
            }
            entryCount = total
            cdSize = size64
            cdOffset = offset64
        }
        guard cdSize > 0, cdSize <= 128 * 1024 * 1024, entryCount <= 200_000,
              let directory = read(at: cdOffset, count: Int(cdSize)) else {
            return false
        }
        let dir = [UInt8](directory)
        var cursor = 0
        var scanned: Int64 = 0
        while cursor + 46 <= dir.count, scanned < entryCount {
            guard Self.u32(dir, cursor) == 0x0201_4b50,
                  let method = Self.u16(dir, cursor + 10),
                  var compressed = Self.u32(dir, cursor + 20),
                  var uncompressed = Self.u32(dir, cursor + 24),
                  let nameLen = Self.u16(dir, cursor + 28),
                  let extraLen = Self.u16(dir, cursor + 30),
                  let commentLen = Self.u16(dir, cursor + 32),
                  var localOffset = Self.u32(dir, cursor + 42) else {
                return false
            }
            let nameStart = cursor + 46
            guard nameStart + nameLen + extraLen + commentLen <= dir.count else { return false }
            let name = String(decoding: dir[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            // ZIP64 extra field (0x0001) carries the real
            // values for any 0xFFFFFFFF placeholder, in
            // uncompressed / compressed / offset order.
            if uncompressed == 0xFFFF_FFFF || compressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                var extra = nameStart + nameLen
                let extraEnd = extra + extraLen
                while extra + 4 <= extraEnd {
                    guard let tag = Self.u16(dir, extra), let len = Self.u16(dir, extra + 2) else { break }
                    var p = extra + 4
                    if tag == 0x0001 {
                        if uncompressed == 0xFFFF_FFFF, let v = Self.u64(dir, p) { uncompressed = v; p += 8 }
                        if compressed == 0xFFFF_FFFF, let v = Self.u64(dir, p) { compressed = v; p += 8 }
                        if localOffset == 0xFFFF_FFFF, let v = Self.u64(dir, p) { localOffset = v }
                    }
                    extra += 4 + len
                }
            }
            if entries[name] == nil {
                orderedNames.append(name)
            }
            entries[name] = Entry(
                method: UInt16(method),
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset
            )
            cursor = nameStart + nameLen + extraLen + commentLen
            scanned += 1
        }
        return !entries.isEmpty
    }

    private func extract(_ entry: Entry, cap: Int64) -> Data? {
        guard entry.uncompressedSize > 0, entry.uncompressedSize <= cap,
              entry.compressedSize > 0, entry.compressedSize <= cap,
              let header = read(at: entry.localHeaderOffset, count: 30) else {
            return nil
        }
        let h = [UInt8](header)
        guard Self.u32(h, 0) == 0x0403_4b50,
              let nameLen = Self.u16(h, 26),
              let extraLen = Self.u16(h, 28) else {
            return nil
        }
        let dataOffset = entry.localHeaderOffset + 30 + Int64(nameLen) + Int64(extraLen)
        guard let compressed = read(at: dataOffset, count: Int(entry.compressedSize)) else {
            return nil
        }
        switch entry.method {
        case 0:
            return compressed
        case 8:
            var output = Data(count: Int(entry.uncompressedSize))
            let written = output.withUnsafeMutableBytes { dst -> Int in
                compressed.withUnsafeBytes { src -> Int in
                    compression_decode_buffer(
                        dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        Int(entry.uncompressedSize),
                        src.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            return written == Int(entry.uncompressedSize) ? output : nil
        default:
            return nil
        }
    }

    static func u16(_ b: [UInt8], _ o: Int) -> Int? {
        guard o >= 0, o + 2 <= b.count else { return nil }
        return Int(b[o]) | (Int(b[o + 1]) << 8)
    }

    static func u32(_ b: [UInt8], _ o: Int) -> Int64? {
        guard o >= 0, o + 4 <= b.count else { return nil }
        return Int64(b[o])
            | (Int64(b[o + 1]) << 8)
            | (Int64(b[o + 2]) << 16)
            | (Int64(b[o + 3]) << 24)
    }

    static func u64(_ b: [UInt8], _ o: Int) -> Int64? {
        guard o >= 0, o + 8 <= b.count else { return nil }
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(b[o + i]) << (8 * i)
        }
        return value <= UInt64(Int64.max) ? Int64(value) : nil
    }
}


/// Binary Android XML (AXML) reading, just enough to
/// pull resource references out of AndroidManifest.xml
/// and adaptive-icon XML: string pool (UTF-8/UTF-16),
/// resource-ID map, start-element attributes. Every
/// offset is bounds-checked; malformed input yields
/// nil, never a crash.
struct AXMLDocument {
    private let bytes: [UInt8]
    private var strings: [String] = []
    private var resourceIDs: [UInt32] = []

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard bytes.count >= 8,
              PackageZipReader.u32(bytes, 0) == 0x0008_0003 else {
            return nil
        }
        parseChunks()
    }

    private mutating func parseChunks() {
        var offset = 8
        while offset + 8 <= bytes.count {
            guard let type = PackageZipReader.u16(bytes, offset),
                  let size64 = PackageZipReader.u32(bytes, offset + 4),
                  size64 >= 8 else { break }
            let size = Int(size64)
            if type == 0x0001 {
                strings = Self.parseStringPool(bytes, at: offset)
            } else if type == 0x0180 {
                let count = (size - 8) / 4
                resourceIDs = (0..<count).compactMap { i in
                    PackageZipReader.u32(bytes, offset + 8 + i * 4).map { UInt32($0) }
                }
            }
            offset += size
        }
    }

    static func parseStringPool(_ b: [UInt8], at offset: Int) -> [String] {
        guard let count64 = PackageZipReader.u32(b, offset + 8),
              let flags = PackageZipReader.u32(b, offset + 16),
              let stringsStart = PackageZipReader.u32(b, offset + 20),
              count64 <= 1_000_000 else {
            return []
        }
        let count = Int(count64)
        let utf8 = flags & 0x100 != 0
        var result: [String] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            guard let rel = PackageZipReader.u32(b, offset + 28 + i * 4) else {
                result.append("")
                continue
            }
            let p = offset + Int(stringsStart) + Int(rel)
            result.append(utf8 ? decodeUTF8(b, at: p) : decodeUTF16(b, at: p))
        }
        return result
    }

    private static func decodeUTF8(_ b: [UInt8], at start: Int) -> String {
        var p = start
        func length() -> Int? {
            guard p < b.count else { return nil }
            var value = Int(b[p]); p += 1
            if value & 0x80 != 0 {
                guard p < b.count else { return nil }
                value = ((value & 0x7F) << 8) | Int(b[p]); p += 1
            }
            return value
        }
        guard length() != nil, let byteCount = length(), byteCount >= 0,
              p + byteCount <= b.count else {
            return ""
        }
        return String(decoding: b[p..<(p + byteCount)], as: UTF8.self)
    }

    private static func decodeUTF16(_ b: [UInt8], at start: Int) -> String {
        var p = start
        guard let first = PackageZipReader.u16(b, p) else { return "" }
        p += 2
        var count = first
        if first & 0x8000 != 0 {
            guard let second = PackageZipReader.u16(b, p) else { return "" }
            p += 2
            count = ((first & 0x7FFF) << 16) | second
        }
        guard count >= 0, p + count * 2 <= b.count else { return "" }
        var units: [UInt16] = []
        units.reserveCapacity(count)
        for i in 0..<count {
            guard let unit = PackageZipReader.u16(b, p + i * 2) else { return "" }
            units.append(UInt16(unit))
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Reference-typed attribute value for `element`
    /// whose attribute resource ID equals `attrResID`
    /// (e.g. application android:icon = 0x01010002).
    func referenceValue(element: String, attrResID: UInt32) -> UInt32? {
        var offset = 8
        while offset + 8 <= bytes.count {
            guard let type = PackageZipReader.u16(bytes, offset),
                  let size64 = PackageZipReader.u32(bytes, offset + 4),
                  size64 >= 8 else { break }
            let size = Int(size64)
            if type == 0x0102 {
                if let value = startElementReference(at: offset, element: element, attrResID: attrResID) {
                    return value
                }
            }
            offset += size
        }
        return nil
    }

    private func startElementReference(at offset: Int, element: String, attrResID: UInt32) -> UInt32? {
        guard let nameIndex64 = PackageZipReader.u32(bytes, offset + 20),
              nameIndex64 >= 0, nameIndex64 < Int64(strings.count),
              strings[Int(nameIndex64)] == element,
              let attrStart = PackageZipReader.u16(bytes, offset + 24),
              let attrSize = PackageZipReader.u16(bytes, offset + 26),
              let attrCount = PackageZipReader.u16(bytes, offset + 28),
              attrSize >= 20 else {
            return nil
        }
        let base = offset + 16 + attrStart
        for i in 0..<attrCount {
            let a = base + i * attrSize
            guard let attrName = PackageZipReader.u32(bytes, a + 4),
                  attrName >= 0, attrName < Int64(resourceIDs.count),
                  resourceIDs[Int(attrName)] == attrResID,
                  a + 20 <= bytes.count else {
                continue
            }
            // Typed value: dataType at +15, data at +16.
            // 0x01 = reference to another resource.
            guard bytes[a + 15] == 0x01,
                  let value = PackageZipReader.u32(bytes, a + 16) else {
                continue
            }
            return UInt32(value)
        }
        return nil
    }
}

/// resources.arsc reading: resolves a resource ID to
/// its string values across configurations (the file
/// paths an icon ID points at, one per density), with
/// each configuration's density for ranking. Handles
/// sparse and 16-bit-offset type chunks.
struct ARSCDocument {
    private let bytes: [UInt8]
    private var globalStrings: [String] = []

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard bytes.count >= 12,
              PackageZipReader.u16(bytes, 0) == 0x0002 else {
            return nil
        }
        parseGlobalStrings()
    }

    private mutating func parseGlobalStrings() {
        guard let headerSize = PackageZipReader.u16(bytes, 2) else { return }
        var offset = headerSize
        while offset + 8 <= bytes.count {
            guard let type = PackageZipReader.u16(bytes, offset),
                  let size64 = PackageZipReader.u32(bytes, offset + 4),
                  size64 >= 8 else { break }
            if type == 0x0001 {
                globalStrings = AXMLDocument.parseStringPool(bytes, at: offset)
            }
            offset += Int(size64)
        }
    }

    enum Value {
        case string(density: Int, value: String)
        case reference(density: Int, id: UInt32)
    }

    func values(for resID: UInt32) -> [Value] {
        let packageID = Int(resID >> 24)
        let typeID = Int((resID >> 16) & 0xFF)
        let entryIndex = Int(resID & 0xFFFF)
        var result: [Value] = []
        guard let headerSize = PackageZipReader.u16(bytes, 2) else { return result }
        var offset = headerSize
        while offset + 8 <= bytes.count {
            guard let type = PackageZipReader.u16(bytes, offset),
                  let chunkHeader = PackageZipReader.u16(bytes, offset + 2),
                  let size64 = PackageZipReader.u32(bytes, offset + 4),
                  size64 >= 8 else { break }
            let size = Int(size64)
            if type == 0x0200,
               let pid = PackageZipReader.u32(bytes, offset + 8),
               Int(pid) == packageID {
                collectPackage(
                    at: offset, headerSize: chunkHeader, size: size,
                    typeID: typeID, entryIndex: entryIndex, into: &result
                )
            }
            offset += size
        }
        return result
    }

    private func collectPackage(at start: Int, headerSize: Int, size: Int, typeID: Int, entryIndex: Int, into result: inout [Value]) {
        var offset = start + headerSize
        let end = min(bytes.count, start + size)
        while offset + 8 <= end {
            guard let type = PackageZipReader.u16(bytes, offset),
                  let chunkHeader = PackageZipReader.u16(bytes, offset + 2),
                  let size64 = PackageZipReader.u32(bytes, offset + 4),
                  size64 >= 8 else { break }
            if type == 0x0201 {
                collectType(
                    at: offset, headerSize: chunkHeader,
                    typeID: typeID, entryIndex: entryIndex, into: &result
                )
            }
            offset += Int(size64)
        }
    }

    private func collectType(at start: Int, headerSize: Int, typeID: Int, entryIndex: Int, into result: inout [Value]) {
        guard start + 20 <= bytes.count,
              Int(bytes[start + 8]) == typeID,
              let entryCount64 = PackageZipReader.u32(bytes, start + 12),
              let entriesStart = PackageZipReader.u32(bytes, start + 16),
              entryIndex < Int(entryCount64) else {
            return
        }
        let flags = bytes[start + 9]
        // ResTable_config density: config begins at
        // +20; density is the u16 at config+14.
        let density = PackageZipReader.u16(bytes, start + 34) ?? 0
        var entryOffset: Int?
        if flags & 0x01 != 0 {
            // Sparse: (index u16, offset u16 in 4-byte units).
            let count = Int(entryCount64)
            for i in 0..<count {
                let p = start + headerSize + i * 4
                guard let idx = PackageZipReader.u16(bytes, p),
                      let off = PackageZipReader.u16(bytes, p + 2) else { break }
                if idx == entryIndex {
                    entryOffset = off * 4
                    break
                }
            }
        } else if flags & 0x02 != 0 {
            // 16-bit offsets, 0xFFFF = absent.
            if let v = PackageZipReader.u16(bytes, start + headerSize + entryIndex * 2), v != 0xFFFF {
                entryOffset = v * 4
            }
        } else {
            if let v = PackageZipReader.u32(bytes, start + headerSize + entryIndex * 4), v != 0xFFFF_FFFF {
                entryOffset = Int(v)
            }
        }
        guard let rel = entryOffset else { return }
        let entry = start + Int(entriesStart) + rel
        guard let entrySize = PackageZipReader.u16(bytes, entry),
              let entryFlags = PackageZipReader.u16(bytes, entry + 2),
              entryFlags & 0x0001 == 0 else {
            return // complex (map) entries are not icons
        }
        let valueAt = entry + entrySize
        guard valueAt + 8 <= bytes.count else { return }
        let dataType = bytes[valueAt + 3]
        guard let data = PackageZipReader.u32(bytes, valueAt + 4) else { return }
        switch dataType {
        case 0x03: // string in the global pool
            if data >= 0, data < Int64(globalStrings.count) {
                result.append(.string(density: density, value: globalStrings[Int(data)]))
            }
        case 0x01: // reference
            result.append(.reference(density: density, id: UInt32(data)))
        default:
            break
        }
    }
}

/// APK icon: manifest android:icon (then roundIcon)
/// resolved through resources.arsc to the highest
/// density image; adaptive-icon XML resolves one more
/// hop to its foreground. When the resource route
/// fails, a bounded heuristic scan over mipmap/drawable
/// entries named like launchers takes over.
enum APKIconExtractor {
    private static let iconAttr: UInt32 = 0x0101_0002
    private static let roundIconAttr: UInt32 = 0x0101_052C
    private static let drawableAttr: UInt32 = 0x0101_019B

    static func icon(_ fileURL: URL) -> UIImage? {
        guard let zip = PackageZipReader(fileURL) else { return nil }
        return icon(zip)
    }

    /// XAPK: a zip of APKs — icon comes from the base
    /// APK (largest .apk entry), extracted to a temp
    /// file for the normal route.
    static func xapkIcon(_ fileURL: URL) -> UIImage? {
        guard let zip = PackageZipReader(fileURL) else { return nil }
        let apks = zip.orderedNames.filter { $0.lowercased().hasSuffix(".apk") }
        guard let base = apks.max(by: {
            (zip.entries[$0]?.uncompressedSize ?? 0) < (zip.entries[$1]?.uncompressedSize ?? 0)
        }), let data = zip.data(for: base, cap: 900 * 1024 * 1024) else {
            return nil
        }
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "fluxgo-xapk-\(UUID().uuidString).apk", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (try? data.write(to: temp, options: .atomic)) != nil else { return nil }
        return icon(temp)
    }

    private static func icon(_ zip: PackageZipReader) -> UIImage? {
        if let image = resourceIcon(zip) {
            return image
        }
        return heuristicIcon(zip)
    }

    private static func resourceIcon(_ zip: PackageZipReader) -> UIImage? {
        guard let manifestData = zip.data(for: "AndroidManifest.xml", cap: 16 * 1024 * 1024),
              let manifest = AXMLDocument(manifestData),
              let arscData = zip.data(for: "resources.arsc", cap: 128 * 1024 * 1024),
              let arsc = ARSCDocument(arscData) else {
            return nil
        }
        let candidates = [
            manifest.referenceValue(element: "application", attrResID: iconAttr),
            manifest.referenceValue(element: "application", attrResID: roundIconAttr),
        ].compactMap { $0 }
        for resID in candidates {
            if let image = resolve(resID, zip: zip, arsc: arsc, depth: 0) {
                return image
            }
        }
        return nil
    }

    private static func resolve(_ resID: UInt32, zip: PackageZipReader, arsc: ARSCDocument, depth: Int) -> UIImage? {
        guard depth <= 3 else { return nil }
        var paths: [(density: Int, path: String)] = []
        for value in arsc.values(for: resID) {
            switch value {
            case .string(let density, let path):
                paths.append((density, path))
            case .reference(_, let next):
                if let image = resolve(next, zip: zip, arsc: arsc, depth: depth + 1) {
                    return image
                }
            }
        }
        for candidate in ranked(paths) {
            let path = candidate.path
            guard let data = zip.data(for: path, cap: 16 * 1024 * 1024) else { continue }
            if path.lowercased().hasSuffix(".xml") {
                // Adaptive icon: foreground drawable is
                // the visible artwork.
                if let xml = AXMLDocument(data),
                   let foreground = xml.referenceValue(element: "foreground", attrResID: drawableAttr),
                   let image = resolve(foreground, zip: zip, arsc: arsc, depth: depth + 1) {
                    return image
                }
                continue
            }
            if let image = UIImage(data: data) {
                return image
            }
        }
        return nil
    }

    /// Highest density first; nodpi (0xFFFF) ranks with
    /// the top densities, default (0) as mdpi, anydpi
    /// (0xFFFE, adaptive XML) last.
    private static func ranked(_ paths: [(density: Int, path: String)]) -> [(density: Int, path: String)] {
        func score(_ entry: (density: Int, path: String)) -> Int {
            var value: Int
            switch entry.density {
            case 0xFFFF: value = 640
            case 0xFFFE: value = 10
            case 0: value = 160
            default: value = entry.density
            }
            if entry.path.lowercased().hasSuffix(".xml") { value -= 1000 }
            return value
        }
        return paths.sorted { score($0) > score($1) }
    }

    private static func heuristicIcon(_ zip: PackageZipReader) -> UIImage? {
        let densities: [(String, Int)] = [
            ("xxxhdpi", 640), ("xxhdpi", 480), ("xhdpi", 320),
            ("hdpi", 240), ("mdpi", 160), ("nodpi", 640),
        ]
        var best: (score: Int, name: String)?
        for name in zip.orderedNames {
            let lower = name.lowercased()
            guard lower.hasPrefix("res/"),
                  lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.hasSuffix(".jpg") else {
                continue
            }
            let file = (lower as NSString).lastPathComponent
            guard file.contains("ic_launcher") || file.contains("app_icon")
                    || file.contains("launcher_icon") || file == "icon.png" || file == "icon.webp" else {
                continue
            }
            var score = 0
            for (tag, value) in densities where lower.contains(tag) {
                score = max(score, value)
            }
            if file.contains("foreground") { score += 5 }
            if file.contains("round") { score += 2 }
            if best == nil || score > best!.score {
                best = (score, name)
            }
        }
        guard let best,
              let data = zip.data(for: best.name, cap: 16 * 1024 * 1024) else {
            return nil
        }
        return UIImage(data: data)
    }
}

/// IPA icon: CFBundleIconFiles from the app bundle's
/// Info.plist, best pixel size wins. Bundles whose
/// icon lives only in Assets.car fall back to the
/// format badge (car parsing is out of scope).
enum IPAIconExtractor {
    static func icon(_ fileURL: URL) -> UIImage? {
        guard let zip = PackageZipReader(fileURL) else { return nil }
        guard let plistName = zip.orderedNames.first(where: { name in
            let parts = name.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload"
                && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }), let plistData = zip.data(for: plistName, cap: 16 * 1024 * 1024),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }
        let appDir = (plistName as NSString).deletingLastPathComponent
        var bases: [String] = []
        for rootKey in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = plist[rootKey] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] {
                bases.append(contentsOf: files)
            }
        }
        if let files = plist["CFBundleIconFiles"] as? [String] {
            bases.append(contentsOf: files)
        }
        if bases.isEmpty { bases = ["AppIcon"] }
        var candidates: [(score: Int, name: String)] = []
        for name in zip.orderedNames {
            guard name.hasPrefix(appDir + "/") else { continue }
            let file = (name as NSString).lastPathComponent
            guard file.lowercased().hasSuffix(".png"),
                  bases.contains(where: { file.hasPrefix($0) }) else {
                continue
            }
            candidates.append((pixelScore(file), name))
        }
        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            if let data = zip.data(for: candidate.name, cap: 16 * 1024 * 1024),
               let image = UIImage(data: data) {
                return image
            }
        }
        return nil
    }

    /// "AppIcon60x60@3x" -> 180, "AppIcon76x76@2x" -> 152.
    private static func pixelScore(_ file: String) -> Int {
        var points = 0
        var scale = 1
        let ns = file as NSString
        let xRange = ns.range(of: "x", options: .backwards)
        if xRange.location != NSNotFound {
            let before = ns.substring(to: xRange.location)
            let digits = before.reversed().prefix { $0.isNumber || $0 == "." }
            points = Int(Double(String(digits.reversed())) ?? 0)
        }
        if file.contains("@3x") { scale = 3 } else if file.contains("@2x") { scale = 2 }
        return points * scale
    }
}


/// EXE icon: PE resource tree walk (RT_GROUP_ICON
/// picks the largest image, RT_ICON carries its data).
/// PNG-compressed entries decode directly; DIB entries
/// (32/24/8 bpp) convert through a manual BGRA build
/// with AND-mask alpha when the XOR mask has none.
/// Best effort throughout — anything unexpected
/// returns nil and the format badge stays.
enum PEIconExtractor {
    static func icon(_ fileURL: URL) -> UIImage? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        let reader = PEReader(handle: handle)
        return reader.icon()
    }

    private final class PEReader {
        private let handle: FileHandle
        private var sections: [(virtualSize: Int64, virtualAddress: Int64, rawSize: Int64, rawPointer: Int64)] = []
        private var resourceBase: Int64 = 0

        init(handle: FileHandle) {
            self.handle = handle
        }

        func icon() -> UIImage? {
            guard let dos = read(at: 0, count: 64), dos.count == 64 else { return nil }
            let d = [UInt8](dos)
            guard d[0] == 0x4D, d[1] == 0x5A, // MZ
                  let peOffset = PackageZipReader.u32(d, 0x3C) else {
                return nil
            }
            guard let peHead = read(at: peOffset, count: 24), peHead.count == 24 else { return nil }
            let p = [UInt8](peHead)
            guard p[0] == 0x50, p[1] == 0x45, p[2] == 0, p[3] == 0, // PE\0\0
                  let sectionCount = PackageZipReader.u16(p, 6),
                  let optionalSize = PackageZipReader.u16(p, 20),
                  sectionCount > 0, sectionCount <= 96 else {
                return nil
            }
            let optionalOffset = peOffset + 24
            guard let optional = read(at: optionalOffset, count: optionalSize),
                  optional.count == optionalSize else {
                return nil
            }
            let o = [UInt8](optional)
            guard let magic = PackageZipReader.u16(o, 0) else { return nil }
            let directoriesAt = magic == 0x20B ? 112 : 96
            guard let resourceRVA = PackageZipReader.u32(o, directoriesAt + 16),
                  resourceRVA > 0 else {
                return nil
            }
            let sectionTable = optionalOffset + Int64(optionalSize)
            for i in 0..<sectionCount {
                guard let raw = read(at: sectionTable + Int64(i * 40), count: 40), raw.count == 40 else {
                    return nil
                }
                let s = [UInt8](raw)
                guard let vSize = PackageZipReader.u32(s, 8),
                      let vAddr = PackageZipReader.u32(s, 12),
                      let rawSize = PackageZipReader.u32(s, 16),
                      let rawPtr = PackageZipReader.u32(s, 20) else {
                    return nil
                }
                sections.append((vSize, vAddr, rawSize, rawPtr))
            }
            guard let base = offset(forRVA: resourceRVA) else { return nil }
            resourceBase = base
            return iconFromResources()
        }

        private func iconFromResources() -> UIImage? {
            var iconData: [Int: (rva: Int64, size: Int64)] = [:]
            var groupData: Data?
            for (typeID, typeOffset) in entries(at: resourceBase) {
                guard typeOffset & 0x8000_0000 != 0 else { continue }
                let typeDir = resourceBase + Int64(typeOffset & 0x7FFF_FFFF)
                for (id, idOffset) in entries(at: typeDir) {
                    guard idOffset & 0x8000_0000 != 0 else { continue }
                    let langDir = resourceBase + Int64(idOffset & 0x7FFF_FFFF)
                    for (_, langOffset) in entries(at: langDir) {
                        guard langOffset & 0x8000_0000 == 0,
                              let entry = dataEntry(at: resourceBase + Int64(langOffset)) else {
                            continue
                        }
                        if typeID == 3 {
                            iconData[id] = entry
                        } else if typeID == 14, groupData == nil {
                            if let off = offset(forRVA: entry.rva) {
                                groupData = read(at: off, count: Int(min(entry.size, 65_536)))
                            }
                        }
                        break // first language is enough
                    }
                }
            }
            guard let groupData else {
                // No group: take the largest icon entry.
                guard let largest = iconData.values.max(by: { $0.size < $1.size }) else { return nil }
                return decode(largest)
            }
            let g = [UInt8](groupData)
            guard g.count >= 6, let count = PackageZipReader.u16(g, 4), count > 0, count <= 256 else {
                return nil
            }
            var bestID: Int?
            var bestScore = -1
            for i in 0..<count {
                let e = 6 + i * 14
                guard e + 14 <= g.count,
                      let bitCount = PackageZipReader.u16(g, e + 6),
                      let nid = PackageZipReader.u16(g, e + 12) else {
                    continue
                }
                let width = g[e] == 0 ? 256 : Int(g[e])
                let height = g[e + 1] == 0 ? 256 : Int(g[e + 1])
                let score = width * height * 64 + bitCount
                if score > bestScore, iconData[nid] != nil {
                    bestScore = score
                    bestID = nid
                }
            }
            guard let bestID, let entry = iconData[bestID] else { return nil }
            return decode(entry)
        }

        private func decode(_ entry: (rva: Int64, size: Int64)) -> UIImage? {
            guard entry.size > 0, entry.size <= 16 * 1024 * 1024,
                  let off = offset(forRVA: entry.rva),
                  let data = read(at: off, count: Int(entry.size)) else {
                return nil
            }
            if data.count >= 4, [UInt8](data.prefix(4)) == [0x89, 0x50, 0x4E, 0x47] {
                return UIImage(data: data)
            }
            return Self.image(fromDIB: data)
        }

        private func entries(at offset: Int64) -> [(id: Int, offset: Int64)] {
            guard let head = read(at: offset, count: 16), head.count == 16 else { return [] }
            let h = [UInt8](head)
            guard let named = PackageZipReader.u16(h, 12),
                  let ids = PackageZipReader.u16(h, 14),
                  named + ids <= 4096,
                  let raw = read(at: offset + 16, count: (named + ids) * 8) else {
                return []
            }
            let b = [UInt8](raw)
            var result: [(Int, Int64)] = []
            for i in 0..<(named + ids) {
                guard let name = PackageZipReader.u32(b, i * 8),
                      let off = PackageZipReader.u32(b, i * 8 + 4) else {
                    continue
                }
                // Named entries (high bit set) are not
                // icon types/ids we look for.
                if name & 0x8000_0000 == 0 {
                    result.append((Int(name), off))
                }
            }
            return result
        }

        private func dataEntry(at offset: Int64) -> (rva: Int64, size: Int64)? {
            guard let raw = read(at: offset, count: 16), raw.count == 16 else { return nil }
            let b = [UInt8](raw)
            guard let rva = PackageZipReader.u32(b, 0),
                  let size = PackageZipReader.u32(b, 4) else {
                return nil
            }
            return (rva, size)
        }

        private func offset(forRVA rva: Int64) -> Int64? {
            for section in sections {
                let span = max(section.virtualSize, section.rawSize)
                if rva >= section.virtualAddress, rva < section.virtualAddress + span {
                    return section.rawPointer + (rva - section.virtualAddress)
                }
            }
            return nil
        }

        private func read(at offset: Int64, count: Int) -> Data? {
            guard offset >= 0, count >= 0 else { return nil }
            do {
                try handle.seek(toOffset: UInt64(offset))
                return try handle.read(upToCount: count)
            } catch {
                return nil
            }
        }

        /// BITMAPINFOHEADER DIB -> UIImage. Height in
        /// the header counts XOR + AND masks, so the
        /// image height is half of it; rows are
        /// bottom-up. 32/24/8 bpp only.
        static func image(fromDIB data: Data) -> UIImage? {
            let b = [UInt8](data)
            guard b.count >= 40,
                  let headerSize64 = PackageZipReader.u32(b, 0),
                  headerSize64 >= 40,
                  let width64 = PackageZipReader.u32(b, 4),
                  let height64 = PackageZipReader.u32(b, 8),
                  let bitCount = PackageZipReader.u16(b, 14),
                  let compression = PackageZipReader.u32(b, 16),
                  compression == 0 else {
                return nil
            }
            let width = Int(width64)
            let height = Int(height64) / 2
            guard width > 0, width <= 1024, height > 0, height <= 1024 else { return nil }
            let headerSize = Int(headerSize64)
            var palette: [(UInt8, UInt8, UInt8)] = []
            if bitCount <= 8 {
                let used = PackageZipReader.u32(b, 32) ?? 0
                let count = used > 0 ? Int(used) : (1 << bitCount)
                guard count <= 256 else { return nil }
                for i in 0..<count {
                    let p = headerSize + i * 4
                    guard p + 4 <= b.count else { return nil }
                    palette.append((b[p + 2], b[p + 1], b[p])) // R, G, B
                }
            }
            let pixelStart = headerSize + palette.count * 4
            let rowStride = ((width * bitCount + 31) / 32) * 4
            guard pixelStart + rowStride * height <= b.count else { return nil }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            var anyAlpha = false
            for row in 0..<height {
                let srcRow = height - 1 - row
                let rowStart = pixelStart + srcRow * rowStride
                for col in 0..<width {
                    let dst = (row * width + col) * 4
                    switch bitCount {
                    case 32:
                        let s = rowStart + col * 4
                        pixels[dst] = b[s + 2]
                        pixels[dst + 1] = b[s + 1]
                        pixels[dst + 2] = b[s]
                        pixels[dst + 3] = b[s + 3]
                        if b[s + 3] != 0 { anyAlpha = true }
                    case 24:
                        let s = rowStart + col * 3
                        pixels[dst] = b[s + 2]
                        pixels[dst + 1] = b[s + 1]
                        pixels[dst + 2] = b[s]
                        pixels[dst + 3] = 255
                    case 8:
                        let index = Int(b[rowStart + col])
                        guard index < palette.count else { return nil }
                        let (r, g, bl) = palette[index]
                        pixels[dst] = r
                        pixels[dst + 1] = g
                        pixels[dst + 2] = bl
                        pixels[dst + 3] = 255
                    default:
                        return nil
                    }
                }
            }
            if bitCount == 32, !anyAlpha {
                // No alpha channel: the AND mask after
                // the XOR mask decides transparency
                // (bit 1 = transparent).
                let maskStart = pixelStart + rowStride * height
                let maskStride = ((width + 31) / 32) * 4
                if maskStart + maskStride * height <= b.count {
                    for row in 0..<height {
                        let srcRow = height - 1 - row
                        let rowStart = maskStart + srcRow * maskStride
                        for col in 0..<width {
                            let byte = b[rowStart + col / 8]
                            let bit = (byte >> (7 - (col % 8))) & 1
                            let dst = (row * width + col) * 4
                            if bit == 1 {
                                // Premultiplied: transparent
                                // pixels carry no color.
                                pixels[dst] = 0
                                pixels[dst + 1] = 0
                                pixels[dst + 2] = 0
                                pixels[dst + 3] = 0
                            } else {
                                pixels[dst + 3] = 255
                            }
                        }
                    }
                } else {
                    for i in stride(from: 3, to: pixels.count, by: 4) {
                        pixels[i] = 255
                    }
                }
            }
            guard let provider = CGDataProvider(data: Data(pixels) as CFData),
                  let cgImage = CGImage(
                      width: width, height: height,
                      bitsPerComponent: 8, bitsPerPixel: 32,
                      bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                      provider: provider, decode: nil,
                      shouldInterpolate: true, intent: .defaultIntent
                  ) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }
    }
}

/// Completed-file thumbnail: installer packages show
/// their own icon with a small format capsule on the
/// corner (icon first, format as the auxiliary mark);
/// everything else — and packages whose icon cannot
/// be read — keeps the full format badge.
struct PackageIconView: View {
    let fileURL: URL
    let fileName: String
    var size: CGFloat = 38
    /// Package kind read from content by the section;
    /// when present the format capsule names the real
    /// format, not whatever suffix the name carries.
    var detectedKind: InstallPackageKind?

    @State private var icon: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let icon {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.26))
            } else {
                FileFormatBadge(
                    fileName: fileName,
                    size: size,
                    overrideText: detectedKind?.badgeText,
                    overrideColor: detectedKind?.badgeColor
                )
            }
            if icon != nil, let text = detectedKind?.badgeText ?? FileFormatStyle.badgeText(fileName: fileName) {
                Text(text)
                    .font(.system(size: max(7, size * 0.20), weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(detectedKind?.badgeColor ?? FileFormatStyle.color(fileName: fileName), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            Color(.systemBackground).opacity(0.85), lineWidth: 1
                        )
                    }
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: fileURL.path) {
            guard PackageIconLoader.mightBePackage(fileURL) else { return }
            icon = await PackageIconLoader.icon(for: fileURL)
        }
    }
}
