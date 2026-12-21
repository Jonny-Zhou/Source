import SwiftUI
import PhotosUI

// MARK: - 文件夹面板（规格：宽 min(屏宽−56,374)，圆角 36，标题 20pt，3 列 64pt 图标，9 个一页）

struct FolderPanel: View {
    var folder: DeskItem
    var W: CGFloat
    var scale: CGFloat
    var ns: Namespace.ID
    var onClose: () -> Void
    var onOpen: (DeskApp) -> Void
    var onRemoveMember: (String) -> Void
    var onRename: (String) -> Void
    @State private var showRename = false
    @State private var newName = ""
    @State private var folderPage = 0

    private var chunks: [[String]] {
        let m = folder.members ?? []
        return stride(from: 0, to: max(m.count, 1), by: 9).map { Array(m[$0..<min($0 + 9, m.count)]) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
                .onTapGesture { onClose() }
            VStack(spacing: 16 * scale) {
                Text(folder.folderName ?? "文件夹")
                    .font(.system(size: 20 * scale, weight: .semibold))
                    .onTapGesture { newName = folder.folderName ?? ""; showRename = true }
                TabView(selection: $folderPage) {
                    ForEach(Array(chunks.enumerated()), id: \.offset) { idx, chunk in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22 * scale), count: 3),
                                  spacing: 20 * scale) {
                            ForEach(chunk, id: \.self) { id in
                                if let app = Catalog.app(id) {
                                    VStack(spacing: 5 * scale) {
                                        AppIconView(app: app, size: 64 * scale)
                                        Text(app.name).font(.system(size: 12 * scale)).lineLimit(1)
                                    }
                                    .onTapGesture { onOpen(app) }
                                    .contextMenu {
                                        Button { onOpen(app) } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                                        Button { onRemoveMember(id) } label: { Label("移出文件夹", systemImage: "folder.badge.minus") }
                                    }
                                }
                            }
                        }
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: chunks.count > 1 ? .always : .never))
                .frame(height: 3 * (64 * scale + 17 * scale) + 2 * 20 * scale)
            }
            .padding(24 * scale)
            .frame(width: min(W - 56 * scale, 374 * scale))
            .systemGlass(cornerRadius: 36 * scale)
            .matchedGeometryEffect(id: "folder-\(folder.id)", in: ns)
        }
        .alert("文件夹名称", isPresented: $showRename) {
            TextField("名称", text: $newName)
            Button("确定") { if !newName.isEmpty { onRename(newName) } }
            Button("取消", role: .cancel) {}
        }
    }
}

// MARK: - 今日视图（最左页）

struct TodayView: View {
    var scale: CGFloat
    var open: (DeskApp) -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 16 * scale) {
                Text("今日").font(.largeTitle.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "clock", widgetSize: "4x2"), width: 350 * scale, height: 170 * scale)
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "weather", widgetSize: "4x2"), width: 350 * scale, height: 170 * scale)
                HStack(spacing: 16 * scale) {
                    WidgetView(item: DeskItem(kind: .widget, widgetKind: "calendar", widgetSize: "2x2"), width: 162 * scale, height: 170 * scale)
                    WidgetView(item: DeskItem(kind: .widget, widgetKind: "battery", widgetSize: "2x2"), width: 162 * scale, height: 170 * scale)
                }
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "notes", widgetSize: "4x2"), width: 350 * scale, height: 170 * scale)
            }
            .padding(.horizontal, 24 * scale)
            .padding(.top, 70 * scale)
            .padding(.bottom, 160 * scale)
        }
    }
}

// MARK: - App 资源库（最右页）

struct AppLibraryView: View {
    @EnvironmentObject var store: DeskStore
    var scale: CGFloat
    var open: (DeskApp) -> Void
    var onAddHome: (String) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20 * scale) {
                Text("App 资源库").font(.largeTitle.weight(.bold))
                ForEach(Catalog.categories, id: \.self) { cat in
                    let apps = Catalog.all.filter { $0.category == cat }
                    if !apps.isEmpty {
                        VStack(alignment: .leading, spacing: 10 * scale) {
                            Text(cat).font(.headline)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16 * scale), count: 4), spacing: 16 * scale) {
                                ForEach(apps) { app in
                                    VStack(spacing: 5 * scale) {
                                        AppIconView(app: app, size: 60 * scale)
                                        Text(app.name).font(.system(size: 12 * scale)).lineLimit(1)
                                    }
                                    .onTapGesture { open(app) }
                                    .contextMenu {
                                        Button { open(app) } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                                        if !store.isOnHome(app.id) {
                                            Button { onAddHome(app.id) } label: { Label("添加到主屏幕", systemImage: "plus.app") }
                                        }
                                    }
                                }
                            }
                            .padding(14 * scale)
                            .systemGlass(cornerRadius: 24 * scale)
                        }
                    }
                }
            }
            .padding(.horizontal, 20 * scale)
            .padding(.top, 70 * scale)
            .padding(.bottom, 160 * scale)
        }
    }
}

// MARK: - 聚焦搜索（规格：全屏系统材质层，搜索胶囊高 36，Siri 建议 4×2）

struct SpotlightOverlay: View {
    @EnvironmentObject var store: DeskStore
    var scale: CGFloat
    var safeTop: CGFloat
    var open: (DeskApp) -> Void
    var onAddHome: (String) -> Void
    var onClose: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var results: [DeskApp] {
        if query.isEmpty { return store.settings.searchSuggestions ? Array(Catalog.all.prefix(8)) : [] }
        return Catalog.all.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.id.contains(query.lowercased()) }
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                .onTapGesture { onClose() }
            VStack(spacing: 16 * scale) {
                HStack(spacing: 10 * scale) {
                    HStack(spacing: 6 * scale) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12 * scale)
                    .frame(height: 36 * scale)
                    .systemGlass(cornerRadius: 18 * scale, interactive: true)
                    Button("取消") { onClose() }
                }
                .padding(.top, safeTop + 8)

                ScrollView {
                    if query.isEmpty && store.settings.searchSuggestions {
                        VStack(alignment: .leading, spacing: 12 * scale) {
                            Text("Siri 建议").font(.system(size: 15 * scale, weight: .semibold))
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16 * scale), count: 4), spacing: 18 * scale) {
                                ForEach(results) { app in
                                    VStack(spacing: 5 * scale) {
                                        AppIconView(app: app, size: 60 * scale)
                                        Text(app.name).font(.system(size: 12 * scale)).lineLimit(1)
                                    }
                                    .onTapGesture { open(app) }
                                    .contextMenu {
                                        if !store.isOnHome(app.id) {
                                            Button { onAddHome(app.id) } label: { Label("添加到主屏幕", systemImage: "plus.app") }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(results) { app in
                                Button { open(app) } label: {
                                    HStack(spacing: 12 * scale) {
                                        AppIconView(app: app, size: 40 * scale)
                                        Text(app.name).foregroundStyle(.primary)
                                        Spacer()
                                        if store.badge(for: app.id) > 0 {
                                            Text("\(store.badge(for: app.id))").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 8 * scale)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if !store.isOnHome(app.id) {
                                        Button { onAddHome(app.id) } label: { Label("添加到主屏幕", systemImage: "plus.app") }
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16 * scale)
        }
        .onAppear { focused = true }
    }
}

// MARK: - 外观（编辑菜单，iOS 18 自定义档）

struct AppearanceSheet: View {
    @EnvironmentObject var store: DeskStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("图标外观") {
                    Picker("图标", selection: Binding(get: { store.settings.iconMode }, set: { store.settings.iconMode = $0; store.save() })) {
                        ForEach(IconMode.allCases, id: \.rawValue) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    if store.settings.iconMode == .tinted {
                        ColorPicker("染色颜色", selection: Binding(
                            get: { Color(hex: store.settings.tintHex) },
                            set: { store.settings.tintHex = $0.hexValue; store.save() }))
                    }
                    Toggle("大图标", isOn: Binding(get: { store.settings.largeIcons }, set: { store.settings.largeIcons = $0; store.save() }))
                }
                Section("界面外观") {
                    Picker("外观", selection: Binding(get: { store.settings.appearance }, set: { store.settings.appearance = $0; store.save() })) {
                        ForEach(AppearanceMode.allCases, id: \.rawValue) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("自定义")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 设置（强参考 iOS 27 设置样式：系统 List 分组）

struct SettingsView: View {
    @EnvironmentObject var store: DeskStore
    @Environment(\.dismiss) var dismiss
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var showResetConfirm = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.title2).foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("PureDesk").font(.headline)
                            Text("纯桌面 · 全系统组件").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("壁纸") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(0..<WallpaperPresets.names.count, id: \.self) { i in
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(LinearGradient(colors: WallpaperPresets.colors(i, dark: false), startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 56, height: 92)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(Color.accentColor, lineWidth: store.settings.wallpaperPreset == i && store.wallpaperImageData == nil ? 3 : 0)
                                        )
                                    Text(WallpaperPresets.names[i]).font(.caption2)
                                }
                                .onTapGesture {
                                    store.settings.wallpaperPreset = i
                                    store.setWallpaperImage(nil)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("从照片选取壁纸", systemImage: "photo")
                    }
                    .onChange(of: photoItem) { item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                await MainActor.run { store.setWallpaperImage(data) }
                            }
                        }
                    }
                    if store.wallpaperImageData != nil {
                        Button("恢复系统色壁纸") { store.setWallpaperImage(nil) }
                    }
                }

                Section("外观") {
                    Picker("界面外观", selection: Binding(get: { store.settings.appearance }, set: { store.settings.appearance = $0; store.save() })) {
                        ForEach(AppearanceMode.allCases, id: \.rawValue) { m in Text(m.title).tag(m) }
                    }
                    Picker("图标外观", selection: Binding(get: { store.settings.iconMode }, set: { store.settings.iconMode = $0; store.save() })) {
                        ForEach(IconMode.allCases, id: \.rawValue) { m in Text(m.title).tag(m) }
                    }
                    if store.settings.iconMode == .tinted {
                        ColorPicker("染色颜色", selection: Binding(
                            get: { Color(hex: store.settings.tintHex) },
                            set: { store.settings.tintHex = $0.hexValue; store.save() }))
                    }
                    Toggle("大图标", isOn: Binding(get: { store.settings.largeIcons }, set: { store.settings.largeIcons = $0; store.save() }))
                }

                Section("桌面") {
                    Toggle("显示通知角标", isOn: Binding(get: { store.settings.showBadges }, set: { store.settings.showBadges = $0; store.save() }))
                    Toggle("搜索建议", isOn: Binding(get: { store.settings.searchSuggestions }, set: { store.settings.searchSuggestions = $0; store.save() }))
                    NavigationLink("页面管理") { PageManageView() }
                    Button("重置主屏幕布局", role: .destructive) { showResetConfirm = true }
                }

                Section("关于") {
                    LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    LabeledContent("桌面", value: "PureDesk 纯桌面")
                    Text("全调用 iOS 系统组件与特性：系统玻璃、系统材质、系统菜单与弹窗、系统动画。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .confirmationDialog("重置主屏幕布局？", isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("重置", role: .destructive) { store.resetLayout() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("桌面与 Dock 将恢复默认，角标清零记录一并恢复。")
            }
        }
    }
}

struct PageManageView: View {
    @EnvironmentObject var store: DeskStore
    var body: some View {
        List {
            ForEach(Array(store.allPages.enumerated()), id: \.offset) { idx, _ in
                Toggle("第 \(idx + 1) 页", isOn: Binding(
                    get: { !store.settings.hiddenPages.contains(idx) },
                    set: { on in
                        if on { store.settings.hiddenPages.removeAll { $0 == idx } }
                        else if !store.settings.hiddenPages.contains(idx) { store.settings.hiddenPages.append(idx) }
                        store.save()
                    }))
            }
        }
        .navigationTitle("页面管理")
    }
}
