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
                // One-tap cleanup: clears every completed
                // file immediately, no confirmation dialog
                // (same direct-delete rule as swipe delete).
                Button {
                    openSwipeID = nil
                    manager.clearCompleted()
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

    private var filtered: [DownloadTask] {
        guard let kindFilter else { return manager.completedTasks }
        return manager.completedTasks.filter { FileKind.of(fileName: $0.fileName) == kindFilter }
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
        let kind = FileKind.of(fileName: task.fileName)
        let selected = selection.contains(task.id)
        return HStack(spacing: 10) {
            if isEditing {
                selectionCircle(selected: selected)
            }
            FileFormatBadge(fileName: task.fileName)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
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
            FileFormatBadge(fileName: task.fileName, size: 52)
            Text(task.fileName)
                .font(.system(size: 12, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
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
        let ext = (task.fileName as NSString).pathExtension.lowercased()
        switch ContainerHost.info.kind {
        case .zContainer:
            if ext == "ipa" { return .ipa }
            if ext == "apk" { return .apk }
            return nil
        case .liveContainer:
            return ext == "ipa" ? .ipa : nil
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
        .onChange(of: openID) { _, newValue in
            if newValue != id && offset != 0 {
                withAnimation(.spring(duration: 0.25)) { offset = 0 }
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
        withAnimation(.spring(duration: 0.25)) { offset = target }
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
        if let problem = verify(fileURL: fileURL, kind: kind) {
            return .failed(problem)
        }
        switch ContainerHost.info.kind {
        case .zContainer:
            return await installViaZContainer(fileURL: fileURL, kind: kind)
        case .liveContainer:
            return await installViaLiveContainer(fileURL: fileURL, originURL: originURL)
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
        let path = kind == .apk ? "/app.apk" : "/app.ipa"
        let server = InstallFileServer(fileURL: fileURL, path: path)
        localServer = server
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
                return .failed("安装链接生成失败")
            }
            let opened = await UIApplication.shared.open(url)
            guard opened else {
                server.stop()
                if localServer === server { localServer = nil }
                return .failed("未能打开 \(hostName)，请确认容器可打开后重试，或用分享发送")
            }
            Task { @MainActor in
                await server.waitUntilServedOrTimeout(seconds: 300)
                server.stop()
                if ContainerInstaller.localServer === server { ContainerInstaller.localServer = nil }
            }
            return .sent("已发送到 \(hostName) 安装，等待确认", log: "loopback sent scheme=\(scheme) kind=\(kind.rawValue)")
        } catch {
            if localServer === server { localServer = nil }
            return .failed("本地派发服务启动失败：\(error.localizedDescription)")
        }
    }
}

/// One-shot loopback file server: serves exactly one
/// path, then stops once the host fetched it or the
/// timeout passes.
final class InstallFileServer: @unchecked Sendable {
    private let fileURL: URL
    private let path: String
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.jonny.fluxgo.installserver")
    private var servedContinuation: CheckedContinuation<Void, Never>?
    private var served = false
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
        stateLock.lock()
        let alreadyServed = served
        stateLock.unlock()
        if alreadyServed { return }
        await withCheckedContinuation { continuation in
            stateLock.lock()
            if served {
                stateLock.unlock()
                continuation.resume()
                return
            }
            servedContinuation = continuation
            stateLock.unlock()
            queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                self?.finishWaiting()
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        finishWaiting()
    }

    private func finishWaiting() {
        stateLock.lock()
        let continuation = servedContinuation
        servedContinuation = nil
        stateLock.unlock()
        continuation?.resume()
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            guard request.contains(path) else {
                let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            self.sendFile(on: connection)
        }
    }

    private func sendFile(on connection: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            connection.cancel()
            return
        }
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                connection.cancel()
                return
            }
            self?.sendChunks(handle: handle, on: connection)
        })
    }

    private func sendChunks(handle: FileHandle, on connection: NWConnection) {
        guard let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty else {
            try? handle.close()
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                guard let self else { return }
                self.stateLock.lock()
                self.served = true
                self.stateLock.unlock()
                self.finishWaiting()
            })
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.sendChunks(handle: handle, on: connection)
        })
    }
}
