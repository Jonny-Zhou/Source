import SwiftUI
import PhotosUI

// 仿 iOS「设置」：分组内嵌列表 + 资料头 + 底部搜索栏 + 推入导航。
// 功能项（外观/壁纸/动画/布局重置）真实生效；无对应功能的分区显示「即将推出」。

enum SettingDestination: Hashable {
    case profile
    case appearance
    case wallpaper
    case animation
    case general
    case about
    case storage
    case layout
    case appsSources
    case modules
}

struct SettingsView: View {
    @ObservedObject var store: DesktopStore
    @State private var searchText = ""
    @State private var path: [SettingDestination] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if searchText.isEmpty {
                    settingsList
                } else {
                    searchResults
                }
            }
            .navigationTitle("设置")
            .navigationDestination(for: SettingDestination.self) { destination in
                destinationView(destination)
            }
            .safeAreaInset(edge: .bottom) { searchBar }
        }
    }

    // MARK: 主列表

    private var settingsList: some View {
        List {
            Section {
                NavigationLink(value: SettingDestination.profile) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(LinearGradient(
                                colors: [Color(hex: 0x5E9BFF), Color(hex: 0x7D5CFF)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ))
                            Text("J")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Jonny")
                                .font(.system(size: 20, weight: .semibold))
                            Text("MimicStore · 本地账户")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section {
                row(.appearance, title: "外观", symbol: "paintpalette.fill", color: 0x5856D6, value: store.appearanceMode.title)
                row(.wallpaper, title: "壁纸", symbol: "photo.fill", color: 0x0A84FF)
                row(.animation, title: "动画", symbol: "sparkles", color: 0xBF5AF2, value: store.zoomAnimationEnabled ? "缩放" : "淡入淡出")
            }
            Section {
                row(.general, title: "通用", symbol: "gearshape.fill", color: 0x8E8E93)
            }
            Section {
                row(.appsSources, title: "应用与源", symbol: "square.grid.2x2.fill", color: 0x0A84FF)
                row(.modules, title: "模块", symbol: "puzzlepiece.extension.fill", color: 0x32ADE6)
            } footer: {
                Text("客体运行时接通后开放。")
            }
            Section {
                row(.about, title: "关于 MimicStore", symbol: "info.circle.fill", color: 0x636366, value: Self.versionText)
            }
        }
        .listStyle(.insetGrouped)
    }

    private var searchResults: some View {
        List {
            ForEach(Self.searchEntries.filter { $0.title.localizedCaseInsensitiveContains(searchText) }, id: \.title) { entry in
                row(entry.destination, title: entry.title, symbol: entry.symbol, color: entry.color)
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if Self.searchEntries.allSatisfy({ !$0.title.localizedCaseInsensitiveContains(searchText) }) {
                Text("无结果")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private struct SearchEntry {
        let title: String
        let symbol: String
        let color: UInt32
        let destination: SettingDestination
    }

    private static let searchEntries: [SearchEntry] = [
        SearchEntry(title: "外观", symbol: "paintpalette.fill", color: 0x5856D6, destination: .appearance),
        SearchEntry(title: "深色模式", symbol: "moon.fill", color: 0x5856D6, destination: .appearance),
        SearchEntry(title: "壁纸", symbol: "photo.fill", color: 0x0A84FF, destination: .wallpaper),
        SearchEntry(title: "动画", symbol: "sparkles", color: 0xBF5AF2, destination: .animation),
        SearchEntry(title: "通用", symbol: "gearshape.fill", color: 0x8E8E93, destination: .general),
        SearchEntry(title: "关于本机", symbol: "iphone", color: 0x636366, destination: .about),
        SearchEntry(title: "存储空间", symbol: "internaldrive.fill", color: 0x8E8E93, destination: .storage),
        SearchEntry(title: "主屏幕布局", symbol: "square.grid.3x3.fill", color: 0x0A84FF, destination: .layout),
        SearchEntry(title: "应用与源", symbol: "square.grid.2x2.fill", color: 0x0A84FF, destination: .appsSources),
        SearchEntry(title: "模块", symbol: "puzzlepiece.extension.fill", color: 0x32ADE6, destination: .modules),
    ]

    // MARK: 底部搜索栏（iOS 26 式）

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        // 模拟玻璃材质面（0.3.31）：半实色调 + 镜面高光，不再
        // 实时模糊下方滚动列表。
        .background { SimulatedGlassBackground(cornerRadius: 0, capsule: true, style: .material) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    // MARK: 行与图标

    private func row(_ destination: SettingDestination, title: String, symbol: String, color: UInt32, value: String? = nil) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 12) {
                SettingsIcon(symbol: symbol, color: color)
                Text(title)
                Spacer()
                if let value {
                    Text(value)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: SettingDestination) -> some View {
        switch destination {
        case .profile, .about:
            AboutView(store: store)
        case .appearance:
            AppearanceView(store: store)
        case .wallpaper:
            WallpaperView(store: store)
        case .animation:
            AnimationSettingsView(store: store)
        case .general:
            GeneralView(store: store)
        case .storage:
            StorageView(store: store)
        case .layout:
            LayoutSettingsView(store: store)
        case .appsSources:
            InertView(title: "应用与源", symbol: "square.grid.2x2.fill", color: 0x0A84FF, text: "软件源管理将在客体运行时接通后开放。")
        case .modules:
            InertView(title: "模块", symbol: "puzzlepiece.extension.fill", color: 0x32ADE6, text: "模块注入管理将在客体运行时接通后开放。")
        }
    }

    static var versionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.13"
    }
}

struct SettingsIcon: View {
    let symbol: String
    let color: UInt32
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(hex: color))
            .frame(width: 29, height: 29)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

// MARK: - 外观

struct AppearanceView: View {
    @ObservedObject var store: DesktopStore
    var body: some View {
        List {
            Section {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Button {
                        store.appearanceMode = mode
                    } label: {
                        HStack {
                            Text(mode.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            if store.appearanceMode == mode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                }
            } header: {
                Text("外观模式")
            } footer: {
                Text("深色模式下桌面壁纸会叠加暗色遮罩，应用窗口切换为黑底。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 壁纸

struct WallpaperView: View {
    @ObservedObject var store: DesktopStore
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        List {
            Section {
                Group {
                    if let image = store.wallpaperImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        DefaultWallpaperView()
                    }
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } footer: {
                Text(store.wallpaperImage == nil ? "当前使用内置默认壁纸（山湖图）。" : "当前使用自定义壁纸。")
            }
            Section {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("从相册选择", systemImage: "photo.on.rectangle")
                }
                Button(role: .destructive) {
                    store.restoreDefaultWallpaper()
                } label: {
                    Label("恢复默认壁纸", systemImage: "arrow.counterclockwise")
                }
                .disabled(store.wallpaperImage == nil)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("壁纸")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run { store.setWallpaper(image) }
                }
            }
        }
    }
}

// MARK: - 动画

struct AnimationSettingsView: View {
    @ObservedObject var store: DesktopStore
    var body: some View {
        List {
            Section {
                Toggle("打开/关闭缩放动画", isOn: $store.zoomAnimationEnabled)
            } footer: {
                Text("开启时应用从图标原位放大打开、收回原位关闭（iOS 式）；关闭时使用快速淡入淡出。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("动画")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 通用 / 关于 / 存储 / 布局

struct GeneralView: View {
    @ObservedObject var store: DesktopStore
    var body: some View {
        List {
            Section {
                NavigationLink(value: SettingDestination.about) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "iphone", color: 0x636366)
                        Text("关于本机")
                    }
                }
                NavigationLink(value: SettingDestination.storage) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "internaldrive.fill", color: 0x8E8E93)
                        Text("存储空间")
                    }
                }
                NavigationLink(value: SettingDestination.layout) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "square.grid.3x3.fill", color: 0x0A84FF)
                        Text("主屏幕布局")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("通用")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    @ObservedObject var store: DesktopStore
    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(LinearGradient(
                            colors: [Color(hex: 0x5E9BFF), Color(hex: 0x7D5CFF)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        Text("J")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Jonny")
                            .font(.system(size: 20, weight: .semibold))
                        Text("MimicStore · 本地账户")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                infoRow("名称", "MimicStore")
                infoRow("版本", SettingsView.versionText)
                infoRow("Bundle ID", Bundle.main.bundleIdentifier ?? "com.jonny.mimicstore")
                infoRow("桌面应用", "\(store.appCount) 个")
                infoRow("桌面页数", "\(store.pageCount) 页")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("关于本机")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
    }
}

struct StorageView: View {
    @ObservedObject var store: DesktopStore
    var body: some View {
        List {
            Section {
                storageRow("应用数据", bytes: store.documentsSize)
                storageRow("壁纸文件", bytes: store.wallpaperFileSize)
                HStack {
                    Text("桌面应用")
                    Spacer()
                    Text("\(store.appCount) 个")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("应用数据包含自定义壁纸与布局存档；客体应用数据将在运行时接通后计入。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func storageRow(_ title: String, bytes: Int64) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .foregroundStyle(.secondary)
        }
    }
}

struct LayoutSettingsView: View {
    @ObservedObject var store: DesktopStore
    @State private var confirmReset = false
    var body: some View {
        List {
            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Text("重置主屏幕布局")
                }
            } footer: {
                Text("图标回到初始位置，Dock 恢复默认。此操作不影响壁纸与外观设置。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("主屏幕布局")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("重置主屏幕布局？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置", role: .destructive) { store.resetLayout() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("图标回到初始位置。")
        }
    }
}

// MARK: - 占位页

struct InertView: View {
    let title: String
    let symbol: String
    let color: UInt32
    let text: String
    var body: some View {
        VStack(spacing: 14) {
            SettingsIcon(symbol: symbol, color: color)
                .scaleEffect(2.2)
                .frame(height: 64)
            Text("即将推出")
                .font(.system(size: 20, weight: .semibold))
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
