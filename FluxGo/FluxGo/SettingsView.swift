import SwiftUI
import UIKit
import UserNotifications
import WebKit

struct SettingsView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var shareLog: ShareItem?
    @State private var showClearCache = false
    @State private var cacheCleared = false
    @AppStorage(AppSettings.maxConnectionsKey) private var maxConnections = 16
    @AppStorage(AppSettings.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(AppSettings.notificationsKey) private var notifications = true
    @AppStorage(AppSettings.appearanceKey) private var appearance = "system"
    @AppStorage(AppSettings.browserUAKey) private var browserUA = "iphone"
    @AppStorage(AppSettings.accentKey) private var accentRaw = AccentPreset.teal.rawValue
    @AppStorage(AppSettings.defaultQualityKey) private var defaultQualityRaw = DefaultQuality.ask.rawValue
    @State private var showClearWebData = false
    @State private var webDataCleared = false
    @State private var rulesVersion = ParserRulesStore.shared.version
    @State private var rulesRefreshing = false

    var body: some View {
        List {
            Section("下载") {
                settingRow(icon: "antenna.radiowaves.left.and.right", color: .blue, title: "最大连接数") {
                    Picker("", selection: $maxConnections) {
                        Text("4").tag(4)
                        Text("8").tag(8)
                        Text("16").tag(16)
                        Text("24").tag(24)
                        Text("32").tag(32)
                    }
                    .labelsHidden()
                    .onChange(of: maxConnections) { _, value in
                        DownloadEngine.maxConnections = value
                    }
                }
                settingRow(icon: "rectangle.stack.fill", color: .orange, title: "默认画质") {
                    Picker("", selection: $defaultQualityRaw) {
                        ForEach(DefaultQuality.allCases, id: \.rawValue) { quality in
                            Text(quality.label).tag(quality.rawValue)
                        }
                    }
                    .labelsHidden()
                }
                Text("批量导入与作者批量下载按默认画质直接下载，不逐个弹选择页；单条链接保留选择页。「每次询问」时批量按最高画质。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                settingRow(icon: "wifi", color: .green, title: "仅 Wi-Fi 下载") {
                    Toggle("", isOn: $wifiOnly).labelsHidden()
                }
                settingRow(icon: "bell.badge.fill", color: .red, title: "下载完成通知") {
                    Toggle("", isOn: $notifications)
                        .labelsHidden()
                        .onChange(of: notifications) { _, value in
                            if value {
                                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                            }
                        }
                }
            }

            Section("浏览器") {
                settingRow(icon: FluxSymbol.name("iphone.gen3", fallback: "iphone"), color: .purple, title: "默认设备模式") {
                    UAModeSegmentedControl(selection: Binding(
                        get: { BrowserUAMode(rawValue: browserUA) ?? .iphone },
                        set: { browserUA = $0.rawValue }
                    ))
                }
                Button(role: .destructive) {
                    showClearWebData = true
                } label: {
                    settingLabel(icon: "trash.fill", color: .red, title: "清除浏览数据")
                }
                Text("iPhone 模式会触发分发站的安装链接并自动解析；桌面 / Android 模式让站点给出直链。浏览器页底部也可随时切换。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("外观") {
                settingRow(icon: "circle.lefthalf.filled", color: .indigo, title: "外观") {
                    Picker("", selection: $appearance) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                VStack(alignment: .leading, spacing: 10) {
                    settingLabel(icon: "paintpalette.fill", color: .pink, title: "强调色")
                    HStack(spacing: 12) {
                        ForEach(AccentPreset.allCases) { preset in
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    accentRaw = preset.rawValue
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 28, height: 28)
                                    if accentRaw == preset.rawValue {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("强调色\(preset.label)")
                        }
                        Spacer()
                    }
                    .padding(.leading, 40)
                }
                .padding(.vertical, 4)
            }

            Section("存储与关于") {
                settingRow(icon: "folder.fill", color: .orange, title: "已完成文件") {
                    Text(Format.bytes(completedBytes)).foregroundStyle(.secondary)
                }
                settingRow(icon: FluxSymbol.name("clock.arrow.circlepath", fallback: "clock"), color: .gray, title: "未完成缓存") {
                    Text(Format.bytes(partialBytes)).foregroundStyle(.secondary)
                }
                Button(role: .destructive) {
                    showClearCache = true
                } label: {
                    settingLabel(icon: "trash.fill", color: .red, title: "清除未完成缓存")
                }
                Button {
                    let log = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appending(path: "Logs/FluxGo.log")
                    if FileManager.default.fileExists(atPath: log.path) {
                        shareLog = ShareItem(url: log)
                    }
                } label: {
                    settingLabel(icon: FluxSymbol.name("doc.text.magnifyingglass", fallback: "doc.text"), color: .teal, title: "分享日志")
                }
                settingRow(icon: "info.circle.fill", color: .blue, title: "版本") {
                    Text(versionText).foregroundStyle(.secondary)
                }
                settingRow(icon: "list.bullet.rectangle.fill", color: .teal, title: "解析规则") {
                    if rulesRefreshing {
                        ProgressView()
                    } else {
                        Text("v\(rulesVersion)").foregroundStyle(.secondary)
                    }
                }
                Button {
                    rulesRefreshing = true
                    Task {
                        await ParserRulesStore.shared.refreshIfNeeded(force: true)
                        rulesVersion = ParserRulesStore.shared.version
                        rulesRefreshing = false
                    }
                } label: {
                    settingLabel(icon: "arrow.triangle.2.circlepath", color: .teal, title: "更新解析规则")
                }
                .disabled(rulesRefreshing)
                Text("解析规则（平台接口、签名参数、页面标记）可远程更新：平台改规则时不用发新版，FluxGo 启动和解析前会自动拉取，失败时用内置规则。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("FluxGo 是专注下载的工具：多连接加速、分块断点续传、后台下载；下载与文件在同一页管理，视频和图片可保存到相册。内置浏览器可拦截安装链接、发现页面媒体资源并解析出真实下载地址；抖音、快手、小红书、哔哩哔哩、微博、X、Instagram、西瓜、微视、YouTube 链接可直接解析下载。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareLog) { item in
            ActivityView(url: item.url)
        }
        .confirmationDialog("清除未完成缓存？", isPresented: $showClearCache, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                manager.clearPartialCache()
                cacheCleared = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已暂停和失败任务的断点数据会被删除，下次下载从头开始。已完成文件不受影响。")
        }
        .alert("已清除", isPresented: $cacheCleared) {
            Button("好", role: .cancel) {}
        }
        .confirmationDialog("清除浏览数据？", isPresented: $showClearWebData, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                let store = WKWebsiteDataStore.default()
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                    Task { @MainActor in webDataCleared = true }
                }
                NotificationCenter.default.post(name: .fluxGoClearHistory, object: nil)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除 Cookie、缓存和浏览历史，网站登录状态会失效。")
        }
        .alert("浏览数据已清除", isPresented: $webDataCleared) {
            Button("好", role: .cancel) {}
        }
    }

    // MARK: Rows

    private func settingLabel(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7)
                .fill(color)
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
            Text(title)
                .foregroundStyle(.primary)
        }
    }

    private func settingRow<Accessory: View>(icon: String, color: Color, title: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 12) {
            settingLabel(icon: icon, color: color, title: title)
            Spacer()
            accessory()
        }
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    private var completedBytes: Int64 {
        manager.completedTasks.reduce(0) { $0 + max(0, $1.totalBytes) }
    }

    private var partialBytes: Int64 {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appending(path: "Downloads/DownloadEngine", directoryHint: .isDirectory)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
