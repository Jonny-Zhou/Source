import SwiftUI
import UIKit

/// Export sheet (TouchRetouch-style): circular preview, format/quality/
/// size settings, and the four destinations. EXIF is written back from
/// the original photo unchanged.
struct ExportView: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var settings = ExportSettings.load()
    @State private var expanded = true
    @State private var busy = false
    @State private var toast: String?
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        preview
                        settingsBar
                        if expanded {
                            settingsPanel
                        }
                        destinationGrid
                        Text("EXIF 与原图一致 · 全本地处理，照片不上传")
                            .font(.caption2)
                            .foregroundStyle(.gray)
                    }
                    .padding(16)
                }
                if busy {
                    ProgressView().tint(.mint).scaleEffect(1.4)
                }
            }
            .navigationTitle("导出照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.gray)
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ShareSheet(items: [shareURL])
            }
        }
        .alert("导出", isPresented: Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )) {
            Button("好", role: .cancel) { toast = nil }
        } message: {
            Text(toast ?? "")
        }
    }

    private var preview: some View {
        Group {
            if let image = model.displayImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 190, height: 190)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white, lineWidth: 4))
            }
        }
        .padding(.top, 8)
    }

    private var settingsBar: some View {
        Button {
            withAnimation { expanded.toggle() }
        } label: {
            HStack {
                Text("设置").font(.headline)
                Spacer()
                Text(settingsSummary).font(.subheadline)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(Color.mint, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var settingsSummary: String {
        let quality = settings.format.supportsQuality ? " 高-\(Int(settings.quality * 100))" : ""
        let sizeText: String
        switch settings.size {
        case .original: sizeText = "\(model.width)×\(model.height)"
        case .custom: sizeText = "宽 \(settings.customWidth)"
        case .small, .medium:
            sizeText = "\(Int(CGFloat(model.width) * settings.size.scale))×\(Int(CGFloat(model.height) * settings.size.scale))"
        }
        return "\(settings.format.title)\(quality) \(sizeText)"
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("格式").foregroundStyle(.gray)
                ForEach(ExportFormat.allCases) { format in
                    Button(format.title) { settings.format = format }
                        .font(.subheadline)
                        .foregroundStyle(settings.format == format ? Color.mint : .gray)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(settings.format == format ? Color.mint.opacity(0.16) : .clear,
                                    in: Capsule())
                }
            }
            if settings.format.supportsQuality {
                HStack(spacing: 10) {
                    Text("质量").foregroundStyle(.gray)
                    Slider(value: $settings.quality, in: 0.3...1.0).tint(.mint)
                    Text("\(Int(settings.quality * 100))")
                        .font(.subheadline.monospacedDigit())
                        .frame(width: 34)
                }
            }
            HStack(spacing: 8) {
                Text("大小").foregroundStyle(.gray)
                ForEach(ExportSize.allCases) { size in
                    Button(size.title) { settings.size = size }
                        .font(.subheadline)
                        .foregroundStyle(settings.size == size ? Color.mint : .gray)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(settings.size == size ? Color.mint.opacity(0.16) : .clear,
                                    in: Capsule())
                }
            }
            if settings.size == .custom {
                HStack(spacing: 10) {
                    Text("宽度").foregroundStyle(.gray)
                    TextField("像素", value: $settings.customWidth, format: .number)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                    Text("px").foregroundStyle(.gray)
                }
            }
            Toggle(isOn: $settings.remember) {
                Text("保存当前设置").font(.subheadline)
            }
            .tint(.mint)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private var destinationGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            destinationButton(title: "另存为副本", systemImage: "doc.on.doc") {
                await perform { data in
                    try await PhotoIO.saveAsCopy(data: data)
                    return "已另存为副本"
                }
            }
            destinationButton(title: "修改原图", systemImage: "doc.badge.gearshape") {
                await perform { data in
                    try await PhotoIO.modifyOriginal(data: data, assetIdentifier: model.assetIdentifier)
                    return "已修改原图（可在照片中还原）"
                }
            }
            destinationButton(title: "复制到剪贴板", systemImage: "doc.on.clipboard") {
                await perform { _ in
                    guard let png = PhotoIO.pngData(image: model.working) else {
                        throw PhotoIO.PhotoError.encodeFailed
                    }
                    UIPasteboard.general.setData(png, forPasteboardType: "public.png")
                    return "已复制到剪贴板"
                }
            }
            destinationButton(title: "打开方式…", systemImage: "square.and.arrow.up.on.square") {
                await perform { data in
                    guard let url = PhotoIO.temporaryFile(data: data, format: settings.format) else {
                        throw PhotoIO.PhotoError.encodeFailed
                    }
                    shareURL = url
                    showShare = true
                    return ""
                }
            }
        }
    }

    private func destinationButton(title: String, systemImage: String,
                                   action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 24))
                Text(title).font(.subheadline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .foregroundStyle(.white)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        }
        .disabled(busy)
    }

    private func perform(_ action: (Data) async throws -> String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        settings.save()
        let image = model.working
        let properties = model.originalProperties
        let current = settings
        let data = await Task.detached(priority: .userInitiated) {
            PhotoIO.encode(image: image, format: current.format, quality: current.quality,
                           size: current.size, customWidth: current.customWidth,
                           originalProperties: properties)
        }.value
        guard let data else {
            toast = PhotoIO.PhotoError.encodeFailed.errorDescription
            return
        }
        do {
            let message = try await action(data)
            if !message.isEmpty { toast = message }
        } catch {
            toast = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// UIKit share sheet bridge （打开方式）.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
