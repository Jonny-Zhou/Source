// 美人图 — 设置（骨架：外观/隐私锁/缓存/关于，等 Jonny 定细项）
import SwiftUI
import UIKit

struct SettingsView: View {
    var scrollTopToken: Int = 0
    /// 是否当前页：页面常驻后 onAppear 不随切页重触发，
    /// 靠 isActive 变 true 刷新缓存大小（原进页刷新行为不变）。
    var isActive: Bool = true
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = Store.shared
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("privacyLock") private var privacyLock = false
    @AppStorage("privacyBlur") private var privacyBlur = true
    @State private var cacheBytes: Int64 = 0
    @State private var clearedTip = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("设置").id("settingsTop")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(MTheme.text(scheme))

                card {
                    row(icon: "circle.lefthalf.filled", title: "外观") {
                        Picker("", selection: $appearance) {
                            Text("跟随系统").tag("system")
                            Text("浅色").tag("light")
                            Text("深色").tag("dark")
                        }
                        .pickerStyle(.menu)
                        .tint(MTheme.text(scheme))
                    }
                    divider
                    row(icon: "eye.slash.fill", title: "后台模糊") {
                        Toggle("", isOn: $privacyBlur)
                            .labelsHidden()
                            .tint(Color(uiColor: .systemGreen))
                    }
                    divider
                    row(icon: "faceid", title: "隐私锁") {
                        Toggle("", isOn: $privacyLock)
                            .labelsHidden()
                            .tint(Color(uiColor: .systemGreen))
                    }
                }

                card {
                    row(icon: "internaldrive", title: "图片缓存") {
                        Text(formatBytes(cacheBytes))
                            .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    }
                    divider
                    Button {
                        ImagePipeline.shared.clearCache()
                        cacheBytes = 0
                        clearedTip = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "trash")
                                .font(.system(size: 17))
                                .frame(width: 26)
                            Text(clearedTip ? "已清理" : "清理缓存")
                                .font(.system(size: 16))
                            Spacer()
                        }
                        .foregroundColor(MTheme.text(scheme))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    divider
                    row(icon: "arrow.down.circle", title: "已下载") {
                        Text("\(store.downloads.count) 套 · \(formatBytes(store.downloadsBytes))")
                            .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    }
                }

                card {
                    row(icon: "info.circle", title: "版本") {
                        Text(versionText)
                            .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 34)
            .background(ScrollOffsetReporter())
        }
        .onChange(of: scrollTopToken) { _ in
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo("settingsTop", anchor: .top)
            }
        }
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
        .onAppear { cacheBytes = ImagePipeline.shared.cacheBytes() }
        .onChange(of: isActive) { active in
            if active { cacheBytes = ImagePipeline.shared.cacheBytes() }
        }
    }

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(v) (\(b))"
    }

    private var divider: some View {
        Rectangle()
            .fill(MTheme.text(scheme).opacity(0.10))
            .frame(height: 0.6)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(radius: 20)
    }

    private func row<Trailing: View>(icon: String, title: String,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundColor(MTheme.text(scheme))
                .frame(width: 26)
            Text(title)
                .font(.system(size: 16))
                .foregroundColor(MTheme.text(scheme))
            Spacer()
            trailing()
        }
    }
}
