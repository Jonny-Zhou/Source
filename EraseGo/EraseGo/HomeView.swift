import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Home screen: quick actions, photo picking, recent projects.
/// Everything is local — the privacy badge says so up front.
struct HomeView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var showFileImporter = false
    @State private var pendingQuickAction: QuickAction?
    @State private var session: EditorSession?
    @State private var recents: [RecentProject] = []
    @State private var showSettings = false
    @State private var loadError: String?

    struct EditorSession: Identifiable {
        let id = UUID()
        var loaded: PhotoIO.LoadedPhoto
        var projectID: String
        var createdAt: Date
        var restoredWorking: PixelImage?
        var quickAction: QuickAction?
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        quickActions
                        pickButtons
                        recentsSection
                        privacyNote
                    }
                    .padding(16)
                }
            }
            .navigationBarHidden(true)
            .preferredColorScheme(.dark)
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await openPicked(item) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                openFile(url)
            }
        }
        .fullScreenCover(item: $session) { session in
            EditorView(loaded: session.loaded, projectID: session.projectID,
                       createdAt: session.createdAt,
                       restoredWorking: session.restoredWorking,
                       quickAction: session.quickAction)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .onAppear { recents = ProjectStore.list() }
        .onOpenURL { url in
            if url.isFileURL { openFile(url) }
        }
        .alert("打开失败", isPresented: Binding(
            get: { loadError != nil },
            set: { if !$0 { loadError = nil } }
        )) {
            Button("好", role: .cancel) { loadError = nil }
        } message: {
            Text(loadError ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("EraseGo")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                Text("本地图片消除")
                    .font(.subheadline)
                    .foregroundStyle(.gray)
            }
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "lock.shield.fill")
                Text("全本地 · 零上传")
                    .font(.caption)
            }
            .foregroundStyle(Color.mint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.mint.opacity(0.14), in: Capsule())
            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .foregroundStyle(.white)
            }
        }
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("快捷功能")
                .font(.headline)
                .foregroundStyle(.white)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                quickButton(title: "消除对象", systemImage: "person.crop.circle.badge.minus", action: .object)
                quickButton(title: "去文字", systemImage: "textformat", action: .text)
                quickButton(title: "去线条", systemImage: "line.diagonal", action: .line)
                quickButton(title: "快速修复", systemImage: "bandage", action: .quickFix)
            }
        }
    }

    private func quickButton(title: String, systemImage: String, action: QuickAction) -> some View {
        Button {
            pendingQuickAction = action
            showPicker = true
        } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 22))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(.white)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var pickButtons: some View {
        HStack(spacing: 12) {
            Button {
                pendingQuickAction = nil
                showPicker = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                    Text("从相册选择").font(.headline)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Color.mint, in: RoundedRectangle(cornerRadius: 16))
            }
            Button {
                pendingQuickAction = nil
                showFileImporter = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                    Text("文件").font(.headline)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 15)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近项目")
                .font(.headline)
                .foregroundStyle(.white)
            if recents.isEmpty {
                Text("还没有项目，选择照片开始消除")
                    .font(.subheadline)
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                    ForEach(recents) { project in
                        Button {
                            openProject(project)
                        } label: {
                            VStack(spacing: 6) {
                                if let image = UIImage(contentsOfFile: ProjectStore.thumbnailURL(for: project).path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 96)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                Text(project.updatedAt, format: .dateTime.month().day().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.gray)
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                ProjectStore.delete(id: project.id)
                                recents = ProjectStore.list()
                            } label: {
                                Label("删除项目", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var privacyNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color.mint)
            Text("照片只在本机处理，不上传、不统计、无账号。消除模型内置，离线可用。")
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Opening photos

    private func openPicked(_ item: PhotosPickerItem) async {
        defer { pickerItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            loadError = "无法读取所选照片"
            return
        }
        let identifier = item.itemIdentifier
        let loaded = await Task.detached(priority: .userInitiated) {
            PhotoIO.load(data: data, assetIdentifier: identifier)
        }.value
        guard let loaded else {
            loadError = "无法读取所选照片"
            return
        }
        session = EditorSession(
            loaded: loaded,
            projectID: UUID().uuidString,
            createdAt: Date(),
            restoredWorking: nil,
            quickAction: pendingQuickAction)
        pendingQuickAction = nil
    }

    private func openFile(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            loadError = "无法读取所选文件"
            return
        }
        let quick = pendingQuickAction
        pendingQuickAction = nil
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                PhotoIO.load(data: data, assetIdentifier: nil)
            }.value
            guard let loaded else {
                loadError = "无法读取所选文件"
                return
            }
            session = EditorSession(
                loaded: loaded,
                projectID: UUID().uuidString,
                createdAt: Date(),
                restoredWorking: nil,
                quickAction: quick)
        }
    }

    private func openProject(_ project: RecentProject) {
        Task {
            let loadedPair = await Task.detached(priority: .userInitiated) { () -> (PhotoIO.LoadedPhoto, PixelImage)? in
                guard let stored = ProjectStore.load(id: project.id),
                      let loaded = PhotoIO.load(data: stored.originalData, assetIdentifier: project.assetIdentifier),
                      let currentUI = UIImage(data: stored.currentData),
                      let currentCG = currentUI.cgImage,
                      let restored = PixelImage(cgImage: currentCG) else { return nil }
                return (loaded, restored)
            }.value
            guard let (loaded, restored) = loadedPair else {
                loadError = "项目已损坏，无法打开"
                return
            }
            session = EditorSession(
                loaded: loaded,
                projectID: project.id,
                createdAt: project.createdAt,
                restoredWorking: restored,
                quickAction: nil)
        }
    }

    /// Open an image handed to the app via Files / share sheet.
    func openExternal(url: URL) {
        openFile(url)
    }
}

// MARK: - Settings / About

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var export = ExportSettings.load()

    var body: some View {
        NavigationStack {
            Form {
                Section("导出默认") {
                    Picker("格式", selection: $export.format) {
                        ForEach(ExportFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    if export.format.supportsQuality {
                        HStack {
                            Text("质量")
                            Slider(value: $export.quality, in: 0.3...1.0)
                            Text("\(Int(export.quality * 100))")
                                .monospacedDigit()
                                .frame(width: 34)
                        }
                    }
                    Picker("大小", selection: $export.size) {
                        ForEach(ExportSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                }
                Section("隐私") {
                    Label("全部处理在本机完成", systemImage: "lock.shield")
                    Label("不上传照片 · 无账号 · 无统计", systemImage: "hand.raised")
                    Label("导出保留原图 EXIF", systemImage: "info.circle")
                }
                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(versionText).foregroundStyle(.gray)
                    }
                    Text("消除引擎：MI-GAN 512（Picsart AI Research，MIT 许可）+ Telea 传统算法；主体识别使用系统 Vision 框架。模型内置于应用，离线可用。")
                        .font(.footnote)
                        .foregroundStyle(.gray)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        export.save()
                        dismiss()
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
