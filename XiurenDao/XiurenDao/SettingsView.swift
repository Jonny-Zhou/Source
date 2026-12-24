// 秀人岛 — 设置（线路 / 隐私 / 浏览 / 存储 / 关于）
import SwiftUI

struct SettingsView: View {
    /// 是否当前页：页面常驻后 onAppear 不随切页重触发，
    /// 靠 isActive 变 true 刷新缓存大小（原进页刷新行为不变）。
    var isActive: Bool = true
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store

    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @AppStorage("privacyBlur") private var privacyBlur = true
    @AppStorage("density") private var densityRaw: String = Density.dense.rawValue
    @AppStorage("slideshowInterval") private var slideshowInterval: Int = 3
    @AppStorage("slideshowStyle") private var slideshowStyleRaw: String = SlideshowStyle.fade.rawValue
    @AppStorage("setSaveDestination") private var setDestinationRaw: String = SaveDestination.app.rawValue
    @AppStorage("askSaveDestination") private var askSaveDestination = true

    @State private var cacheBytes: Int64 = 0
    @State private var retesting = false

    private var downloadedBytes: Int64 { store.downloaded.reduce(0) { $0 + $1.totalBytes } }

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            List {
                lineSection
                privacySection
                browseSection
                saveSection
                storageSection
                aboutSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshCacheSize() }
        .onChange(of: isActive) { active in
            if active { refreshCacheSize() }
        }
    }

    // MARK: - 线路

    private var lineSection: some View {
        Section {
            HStack {
                Label("当前线路", systemImage: "antenna.radiowaves.left.and.right")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text(site.currentHost.isEmpty ? "测速中" : site.currentHost)
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)

            ForEach(site.probes) { probe in
                Button {
                    site.selectMirror(host: probe.host)
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(probe.latencyMs != nil ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(probe.host)
                            .font(.system(size: 14))
                            .foregroundColor(XTheme.text)
                        Spacer()
                        Text(probe.latencyMs.map { "\($0) ms" } ?? "不可用")
                            .font(.system(size: 13))
                            .foregroundColor(XTheme.secondary)
                        if probe.isCurrent {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(XTheme.accent)
                        }
                    }
                }
                .listRowBackground(XTheme.card)
            }

            Button {
                retesting = true
                Task {
                    await site.retestMirrors()
                    retesting = false
                }
            } label: {
                HStack {
                    Label("重新测速", systemImage: "speedometer")
                        .foregroundColor(XTheme.accent)
                    Spacer()
                    if retesting { ProgressView().scaleEffect(0.8).tint(XTheme.secondary) }
                }
            }
            .disabled(retesting)
            .listRowBackground(XTheme.card)
        } header: {
            Text("线路").foregroundColor(XTheme.secondary)
        } footer: {
            Text("点任意线路可手动切换；延迟为最近一次探针结果。")
                .foregroundColor(XTheme.secondary)
        }
    }

    // MARK: - 隐私

    private var privacySection: some View {
        Section {
            Toggle(isOn: $appLockEnabled) {
                Label("应用锁", systemImage: "lock.shield.fill")
                    .foregroundColor(XTheme.text)
            }
            .tint(XTheme.accent)
            .listRowBackground(XTheme.card)

            Toggle(isOn: $privacyBlur) {
                Label("后台模糊", systemImage: "eye.slash.fill")
                    .foregroundColor(XTheme.text)
            }
            .tint(XTheme.accent)
            .listRowBackground(XTheme.card)
        } header: {
            Text("隐私").foregroundColor(XTheme.secondary)
        } footer: {
            Text("应用锁开启后，启动与回到前台需 Face ID / 密码解锁；后台模糊会在切到后台时盖住界面。")
                .foregroundColor(XTheme.secondary)
        }
    }

    // MARK: - 浏览

    private var browseSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("默认密度", systemImage: "square.grid.2x2.fill")
                    .foregroundColor(XTheme.text)
                Picker("默认密度", selection: $densityRaw) {
                    ForEach(Density.allCases, id: \.rawValue) { d in
                        Text(d.label).tag(d.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 4)
            .listRowBackground(XTheme.card)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("幻灯片间隔", systemImage: "play.rectangle.fill")
                        .foregroundColor(XTheme.text)
                    Spacer()
                    Text("\(slideshowInterval) 秒")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(XTheme.secondary)
                }
                Slider(value: Binding(
                    get: { Double(min(max(slideshowInterval, 1), 5)) },
                    set: { slideshowInterval = Int($0.rounded()) }
                ), in: 1...5, step: 1)
                .tint(XTheme.accent)
                HStack {
                    Text("1 秒").font(.system(size: 11)).foregroundColor(XTheme.secondary)
                    Spacer()
                    Text("5 秒").font(.system(size: 11)).foregroundColor(XTheme.secondary)
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(XTheme.card)

            HStack {
                Label("幻灯片转场", systemImage: "rectangle.on.rectangle.angled")
                    .foregroundColor(XTheme.text)
                Spacer()
                Picker("幻灯片转场", selection: $slideshowStyleRaw) {
                    ForEach(SlideshowStyle.allCases) { style in
                        Text(style.label).tag(style.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(XTheme.accent)
            }
            .listRowBackground(XTheme.card)
        } header: {
            Text("浏览").foregroundColor(XTheme.secondary)
        }
    }

    // MARK: - 保存

    private var saveSection: some View {
        Section {
            HStack {
                Label("单张保存", systemImage: "photo")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text("相册「秀人岛」")
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)

            HStack {
                Label("已下载保存", systemImage: "photo.on.rectangle.angled")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text("点击时选择")
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)

            HStack {
                Label("整套下载默认位置", systemImage: "photo.stack")
                    .foregroundColor(XTheme.text)
                Spacer()
                Picker("", selection: $setDestinationRaw) {
                    ForEach(SaveDestination.allCases) { destination in
                        Text(destination.label).tag(destination.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .tint(XTheme.accent)
            }
            .listRowBackground(XTheme.card)

            Toggle(isOn: $askSaveDestination) {
                Label("整套下载时询问位置", systemImage: "questionmark.circle")
                    .foregroundColor(XTheme.text)
            }
            .tint(XTheme.accent)
            .listRowBackground(XTheme.card)

            Text("查看图片时保存单张直接进相册「秀人岛」；已下载图集里保存可单张存相册、整套按标题建相册存入「秀人岛」文件夹，或保存到文件。")
                .font(.system(size: 12))
                .foregroundColor(XTheme.secondary)
                .listRowBackground(XTheme.card)
        } header: {
            Text("保存").foregroundColor(XTheme.secondary)
        }
    }

    // MARK: - 存储

    private var storageSection: some View {
        Section {
            HStack {
                Label("图片缓存", systemImage: "photo.stack")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text(formatBytes(cacheBytes))
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)

            Button(role: .destructive) {
                ImagePipeline.shared.clearCache()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { refreshCacheSize() }
            } label: {
                Label("清理图片缓存", systemImage: "trash")
            }
            .listRowBackground(XTheme.card)

            HStack {
                Label("已下载", systemImage: "arrow.down.circle.fill")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text("\(store.downloaded.count) 个图集 · \(formatBytes(downloadedBytes))")
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)
        } header: {
            Text("存储").foregroundColor(XTheme.secondary)
        } footer: {
            Text("清理缓存只删浏览缓存，不影响已下载图集。")
                .foregroundColor(XTheme.secondary)
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            HStack {
                Label("版本", systemImage: "info.circle.fill")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
            }
            .listRowBackground(XTheme.card)

            HStack {
                Label("发布邮箱", systemImage: "envelope.fill")
                    .foregroundColor(XTheme.text)
                Spacer()
                Text("xiurendao123@pm.me")
                    .font(.system(size: 13))
                    .foregroundColor(XTheme.secondary)
                    .textSelection(.enabled)
            }
            .listRowBackground(XTheme.card)
        } header: {
            Text("关于").foregroundColor(XTheme.secondary)
        } footer: {
            Text("新版本与线路变更通过发布邮箱通知。")
                .foregroundColor(XTheme.secondary)
        }
    }

    private func refreshCacheSize() {
        cacheBytes = ImagePipeline.shared.cacheSizeBytes()
    }
}
