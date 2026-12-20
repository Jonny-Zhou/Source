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
struct CompletedFilesSection: View {
    @EnvironmentObject private var manager: DownloadManager
    let kindFilter: FileKind?
    @State private var shareItem: ShareItem?
    @State private var exportItem: ShareItem?
    @State private var photoAlert: PhotoSaveAlert?
    @State private var savingIDs: Set<UUID> = []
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
                        ForEach(group.tasks) { task in
                            swipeRow(task)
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
        .alert(item: $photoAlert) { alert in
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
            if !manager.completedTasks.isEmpty {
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

    private func fileRow(_ task: DownloadTask) -> some View {
        let kind = FileKind.of(fileName: task.fileName)
        return HStack(spacing: 10) {
            KindIcon(kind: kind)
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
        .padding(11)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            // While swipe actions are open, a tap just
            // closes them instead of previewing.
            if openSwipeID == task.id {
                openSwipeID = nil
                return
            }
            // Tap previews common types; anything QuickLook
            // cannot render falls back to the share sheet.
            let url = manager.fileURL(for: task)
            if QLPreviewController.canPreview(url as NSURL) {
                previewItem = ShareItem(url: url)
            } else {
                shareItem = ShareItem(url: url)
            }
        }
        .contextMenu {
            fileActions(task)
        }
    }

    @ViewBuilder
    private func fileActions(_ task: DownloadTask) -> some View {
        let kind = FileKind.of(fileName: task.fileName)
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
                photoAlert = PhotoSaveAlert(
                    title: "已保存到相册",
                    message: task.fileName
                )
            case .failure(let error):
                FluxLog.write("photo save failed: \(task.fileName) \(error.localizedDescription)")
                photoAlert = PhotoSaveAlert(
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
