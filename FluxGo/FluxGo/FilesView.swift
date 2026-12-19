import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var shareItem: ShareItem?
    @State private var exportItem: ShareItem?

    var body: some View {
        List {
            if manager.completedTasks.isEmpty {
                Text("下载完成的文件会出现在这里。")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
            ForEach(manager.completedTasks) { task in
                HStack(spacing: 10) {
                    Image(systemName: iconName(for: task.fileName))
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.fileName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("\(Format.bytes(task.totalBytes))\(task.finishedAt.map { " · " + Format.date($0) } ?? "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button {
                            shareItem = ShareItem(url: manager.fileURL(for: task))
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            exportItem = ShareItem(url: manager.fileURL(for: task))
                        } label: {
                            Label("保存到「文件」", systemImage: "folder.badge.plus")
                        }
                        Button(role: .destructive) {
                            manager.deleteCompleted(task.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                    }
                }
                .padding(.vertical, 2)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        manager.deleteCompleted(task.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    Button {
                        shareItem = ShareItem(url: manager.fileURL(for: task))
                    } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .tint(.blue)
                }
            }
        }
        .navigationTitle("文件")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareItem) { item in
            ActivityView(url: item.url)
        }
        .fileExporter(
            isPresented: Binding(get: { exportItem != nil }, set: { if !$0 { exportItem = nil } }),
            document: exportItem.map { ExportFileDocument(url: $0.url) },
            contentType: .data,
            defaultFilename: exportItem?.url.lastPathComponent
        ) { _ in
            exportItem = nil
        }
    }

    private func iconName(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "mkv", "avi", "m4v": return "film"
        case "mp3", "m4a", "wav", "flac", "aac": return "music.note"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "photo"
        case "zip", "rar", "7z", "tar", "gz": return "archivebox"
        case "pdf": return "doc.richtext"
        case "ipa": return "app.badge"
        default: return "doc"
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
