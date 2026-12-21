import SwiftUI
import PhotosUI

// MARK: - 文件夹面板（系统玻璃 + 系统弹窗改名）

struct FolderPanel: View {
    var folder: DeskItem
    var ns: Namespace.ID
    var onClose: () -> Void
    var onOpen: (DeskApp) -> Void
    var onRemoveMember: (String) -> Void
    var onRename: (String) -> Void
    @State private var showRename = false
    @State private var newName = ""
    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
                .onTapGesture { onClose() }
            VStack(spacing: 16) {
                Text(folder.folderName ?? "文件夹")
                    .font(.title3.weight(.semibold))
                    .onTapGesture { newName = folder.folderName ?? ""; showRename = true }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 3), spacing: 18) {
                    ForEach(folder.members ?? [], id: \.self) { id in
                        if let app = Catalog.app(id) {
                            VStack(spacing: 4) {
                                AppIconView(app: app, size: 60)
                                Text(app.name).font(.caption2).lineLimit(1)
                            }
                            .onTapGesture { onOpen(app) }
                            .contextMenu {
                                Button { onOpen(app) } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                                Button { onRemoveMember(id) } label: { Label("移出文件夹", systemImage: "folder.badge.minus") }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(width: 320)
            .systemGlass(cornerRadius: 32)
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
    var open: (DeskApp) -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("今日").font(.largeTitle.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "clock", widgetSize: "4x2"), width: 340, height: 150)
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "weather", widgetSize: "4x2"), width: 340, height: 150)
                HStack(spacing: 16) {
                    WidgetView(item: DeskItem(kind: .widget, widgetKind: "calendar", widgetSize: "2x2"), width: 162, height: 150)
                    WidgetView(item: DeskItem(kind: .widget, widgetKind: "battery", widgetSize: "2x2"), width: 162, height: 150)
                }
                WidgetView(item: DeskItem(kind: .widget, widgetKind: "notes", widgetSize: "4x2"), width: 340, height: 150)
            }
            .padding(.horizontal, 24)
            .padding(.top, 70)
            .padding(.bottom, 140)
        }
    }
}

// MARK: - App 资源库（最右页）

struct AppLibraryView: View {
    @EnvironmentObject var store: DeskStore
    var open: (DeskApp) -> Void
    var onAddHome: (String) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("App 资源库").font(.largeTitle.weight(.bold))
                ForEach(Catalog.categories, id: \.self) { cat in
                    let apps = Catalog.all.filter { $0.category == cat }
                    if !apps.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(cat).font(.headline)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
                                ForEach(apps) { app in
                                    VStack(spacing: 4) {
                                        AppIconView(app: app, size: 56)
                                        Text(app.name).font(.caption2).lineLimit(1)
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
                            .padding(14)
                            .systemGlass(cornerRadius: 24)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 70)
            .padding(.bottom, 140)
        }
    }
}

// MARK: - 聚焦搜索（系统搜索栏 + 系统列表）

struct SpotlightView: View {
    @EnvironmentObject var store: DeskStore
    var open: (DeskApp) -> Void
    var onAddHome: (String) -> Void
    @State private var query = ""
    var results: [DeskApp] {
        if query.isEmpty { return store.settings.searchSuggestions ? Array(Catalog.all.prefix(8)) : [] }
        return Catalog.all.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.id.contains(query.lowercased()) }
    }
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty && store.settings.searchSuggestions {
                    Section("Siri 建议") { rows(results) }
                } else {
                    rows(results)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索")
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
    @ViewBuilder
    func rows(_ apps: [DeskApp]) -> some View {
        ForEach(apps) { app in
            Button { open(app) } label: {
                HStack(spacing: 12) {
                    AppIconView(app: app, size: 40)
                    Text(app.name).foregroundStyle(.primary)
                    Spacer()
                    if store.badge(for: app.id) > 0 {
                        Text("\(store.badge(for: app.id))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .contextMenu {
                if !store.isOnHome(app.id) {
                    Button { onAddHome(app.id) } label: { Label("添加到主屏幕", systemImage: "plus.app") }
                }
            }
        }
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
                    LabeledContent("版本", value: "1.0.0")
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
