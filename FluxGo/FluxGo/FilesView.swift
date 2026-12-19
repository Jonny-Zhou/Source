import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var shareItem: ShareItem?
    @State private var exportItem: ShareItem?
    @State private var kindFilter: FileKind?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                storageCard
                kindChips
                if filtered.isEmpty {
                    emptyState
                } else {
                    ForEach(dateGroups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.tasks) { task in
                                fileRow(task)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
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

    // MARK: Storage card

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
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
        .frame(height: 10)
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

    // MARK: Chips + rows

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", kind: nil)
                ForEach(FileKind.allCases) { kind in
                    if manager.completedTasks.contains(where: { FileKind.of(fileName: $0.fileName) == kind }) {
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
                .background(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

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

    private func fileRow(_ task: DownloadTask) -> some View {
        let kind = FileKind.of(fileName: task.fileName)
        return HStack(spacing: 12) {
            KindIcon(kind: kind)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.fileName)
                    .font(.subheadline.weight(.semibold))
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
                Image(systemName: "ellipsis.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .contextMenu {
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
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 14)
                    .frame(width: 132, height: 132)
                Circle()
                    .stroke(Color.accentColor.opacity(0.32), lineWidth: 10)
                    .frame(width: 96, height: 96)
                Image(systemName: "folder")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.top, 36)
            Text(manager.completedTasks.isEmpty ? "暂无文件" : "这个类别下暂无文件")
                .font(.headline)
            Text("下载完成的文件会出现在这里。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 40)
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
