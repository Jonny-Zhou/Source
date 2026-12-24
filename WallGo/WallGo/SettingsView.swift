// WallGo（壁纸走起）— 设置：API key（只存本机 Keychain）、纯净度开关、
// 18+ 警告、key 获取说明、版权声明、代理提示、缓存管理。
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var keyInput = ""
    @State private var cacheText = ""
    @State private var showClearCacheConfirm = false
    @State private var showAllOffAlert = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "设置") { EmptyView() }
            Form {
            Section {
                if settings.hasKey {
                    HStack {
                        Label("API key 已保存", systemImage: "checkmark.seal.fill")
                            .foregroundColor(.green)
                        Spacer()
                        Button("清除", role: .destructive) {
                            settings.clearKey()
                            keyInput = ""
                        }
                    }
                } else {
                    SecureField("粘贴你的 Wallhaven API key", text: $keyInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("保存 key") {
                        settings.saveKey(keyInput)
                        keyInput = ""
                    }
                    .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Wallhaven API key")
            } footer: {
                Text("Key 只保存在这台设备的钥匙串里，不会上传，也不会写进安装包。没有 key 也能刷基础壁纸；key 用来解锁更多内容和你自己 Wallhaven 权限。")
            }

            Section {
                Toggle("安全内容（SFW）", isOn: purityBinding(\.sfwEnabled))
                    .disabled(!settings.hasKey)
                if settings.hasKey {
                    Toggle("擦边内容（Sketchy）", isOn: purityBinding(\.sketchyEnabled))
                    Toggle("18+ 内容（NSFW）", isOn: purityBinding(\.nsfwEnabled))
                }
            } header: {
                Text("内容范围")
            } footer: {
                if settings.hasKey {
                    Text("三档可独立开关，根据个人需求灵活选择。18+ 警告：打开后可能出现成人内容，请确认你已成年，并注意周围环境。")
                }
            }

            Section {
                Link(destination: URL(string: "https://wallhaven.cc/settings/account")!) {
                    Label("打开账号设置（生成 API key）", systemImage: "key.fill")
                }
                Link(destination: URL(string: "https://wallhaven.cc")!) {
                    Label("打开 Wallhaven 官网", systemImage: "safari")
                }
                Link(destination: URL(string: "https://wallhaven.cc/help/api")!) {
                    Label("API 文档", systemImage: "doc.text")
                }
            } header: {
                Text("怎么拿 key")
            } footer: {
                Text("1. 点上面链接，在 wallhaven.cc 注册免费账号并登录（不用申请、不用审核）；\n2. 登录后会直达账号设置页（Account Settings），找到 API key 一栏点生成；\n3. 复制生成的 key，粘贴回上面保存。")
            }

            Section {
                Picker("预览图", selection: $settings.gridPreviewMode) {
                    ForEach(GridPreviewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("详情自动加载原图", isOn: $settings.detailAutoOriginal)
            } header: {
                Text("预览图")
            } footer: {
                Text("网格预览图：标清用官网缩略图，快但糊；原图直接加载原图，清楚但费流量；渐进先缩略图占位、原图后台换上，滑到哪清到哪。详情自动加载原图开着时，点开图片先占位、原图加载好自动换上，下载复用这份原图；关掉后详情里点「显示原图」手动加载。下载永远下原图。")
            }

            Section {
                HStack {
                    Text("图片缓存")
                    Spacer()
                    Text(cacheText).foregroundColor(.secondary)
                }
                Button("清理缓存", role: .destructive) {
                    showClearCacheConfirm = true
                }
            } header: {
                Text("存储")
            } footer: {
                Text("缓存上限 200 MB，超了自动删最旧的。收藏和已存进相册的壁纸不受影响。")
            }

            Section {
                HStack {
                    Text("版本")
                    Spacer()
                    Text("1.0.17 (18)").foregroundColor(.secondary)
                }
            } header: {
                Text("关于 WallGo（壁纸走起）")
            } footer: {
                Text("图片来自 Wallhaven（wallhaven.cc）公开 API，版权归各图片原作者，WallGo 只做浏览与下载，不商用、不收费。\n接口限流 45 次/分钟，刷太快会等一会儿。")
            }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { refreshCacheText() }
        .alert("至少保留一档", isPresented: $showAllOffAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("三档都关了就没图可看了，已自动跳回安全内容。再点一次关闭「安全内容」，就真的全关。")
        }
        .confirmationDialog("清理图片缓存？", isPresented: $showClearCacheConfirm,
                            titleVisibility: .visible) {
            Button("清理", role: .destructive) {
                ImagePipeline.shared.clearCache()
                refreshCacheText()
                AppLog.shared.log("cache cleared")
            }
            Button("取消", role: .cancel) {}
        }
    }

    /// 三档开关逻辑在 SettingsStore.togglePurity（与分类行共用
    /// 同一状态与全关兜底），这里只负责弹提示。
    private func purityBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                guard newValue != settings[keyPath: keyPath] else { return }
                if settings.togglePurity(keyPath) {
                    showAllOffAlert = true
                }
            })
    }

    private func refreshCacheText() {
        let bytes = ImagePipeline.shared.cacheBytes()
        cacheText = String(format: "%.1f MB", Double(bytes) / 1048576.0)
    }
}
