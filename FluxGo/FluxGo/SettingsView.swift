import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var shareLog: ShareItem?
    @State private var showClearCache = false
    @State private var cacheCleared = false
    @AppStorage(AppSettings.maxConnectionsKey) private var maxConnections = 16
    @AppStorage(AppSettings.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(AppSettings.notificationsKey) private var notifications = true
    @AppStorage(AppSettings.appearanceKey) private var appearance = "system"

    var body: some View {
        List {
            Section("下载") {
                Picker("最大连接数", selection: $maxConnections) {
                    Text("4").tag(4)
                    Text("8").tag(8)
                    Text("16").tag(16)
                    Text("24").tag(24)
                    Text("32").tag(32)
                }
                .onChange(of: maxConnections) { _, value in
                    DownloadEngine.maxConnections = value
                }
                Toggle("仅 Wi-Fi 下载", isOn: $wifiOnly)
                Toggle("下载完成通知", isOn: $notifications)
                    .onChange(of: notifications) { _, value in
                        if value {
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                        }
                    }
            }

            Section("外观") {
                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
            }

            Section("存储") {
                HStack {
                    Text("已完成文件")
                    Spacer()
                    Text(Format.bytes(completedBytes)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("未完成缓存")
                    Spacer()
                    Text(Format.bytes(partialBytes)).foregroundStyle(.secondary)
                }
                Button("清除未完成缓存", role: .destructive) {
                    showClearCache = true
                }
            }

            Section("诊断") {
                Button("分享日志") {
                    let log = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appending(path: "Logs/FluxGo.log")
                    if FileManager.default.fileExists(atPath: log.path) {
                        shareLog = ShareItem(url: log)
                    }
                }
            }

            Section("关于") {
                HStack {
                    Text("版本")
                    Spacer()
                    Text(versionText).foregroundStyle(.secondary)
                }
                Text("FluxGo 是只做下载的工具：多连接加速、分块断点续传、后台下载。下载引擎与 zContainer / SourceBox 共用同一套方案。")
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
