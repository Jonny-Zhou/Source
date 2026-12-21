import SwiftUI
import UIKit
import WebKit

// MARK: - UA 模式

/// 浏览器设备伪装模式。IPA 分发站按 UA 判断设备：
/// iPhone 模式触发站点的安装链接（itms-services），
/// 桌面 / Android 模式让站点给出直链或桌面版页面。
enum BrowserUAMode: String, CaseIterable, Identifiable {
    case iphone
    case desktop
    case android

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iphone: return "iPhone"
        case .desktop: return "桌面"
        case .android: return "Android"
        }
    }

    /// 分段控件里的小字（方案 B：图标 + 小字）。
    var shortTitle: String {
        switch self {
        case .iphone: return "苹果"
        case .desktop: return "桌面"
        case .android: return "安卓"
        }
    }

    /// 模式图标：苹果用 SF Symbol，微软四方格与安卓机器人
    /// 用内置模板图（跟随前景色与深浅色）。
    @ViewBuilder
    var icon: some View {
        switch self {
        case .iphone:
            Image(systemName: "apple.logo")
                .font(.system(size: 20))
        case .desktop:
            Image("UAMicrosoft")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
        case .android:
            Image("UAAndroid")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
        }
    }

    var userAgent: String {
        switch self {
        case .iphone:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
        case .desktop:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        case .android:
            return "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
        }
    }

    /// JS 侧 navigator.platform 伪装值（站点常用 JS 判设备）。
    var platform: String {
        switch self {
        case .iphone: return "iPhone"
        case .desktop: return "MacIntel"
        case .android: return "Linux armv8l"
        }
    }

    var maxTouchPoints: Int {
        switch self {
        case .iphone, .android: return 5
        case .desktop: return 0
        }
    }
}

/// 设备模式分段控件（方案 B：图标 + 9pt 小字）。
/// 系统 segmented 放不下图标且点击区太矮，改为自定义：
/// 每段 56×50pt，选中 = 强调色胶囊 + 白色图标小字，
/// 未选灰色；浏览器底栏与设置页共用。
struct UAModeSegmentedControl: View {
    @Binding var selection: BrowserUAMode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(BrowserUAMode.allCases) { mode in
                let selected = selection == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = mode
                    }
                } label: {
                    VStack(spacing: 2) {
                        mode.icon
                            .frame(width: 20, height: 20)
                        Text(mode.shortTitle)
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .frame(width: 56, height: 50)
                    .background {
                        if selected {
                            Capsule().fill(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
}

// MARK: - 模型

struct BrowserHistoryItem: Codable, Identifiable {
    var id: String { urlString }
    var urlString: String
    var title: String
    var date: Date
}

struct SniffedLink: Identifiable {
    var id: String { url.absoluteString }
    var url: URL
    var text: String
    var kind: String
}

/// Edge-style tab. One WKWebView serves all tabs;
/// switching a tab loads its URL (page state beyond
/// the URL is not kept per tab).
struct BrowserTab: Identifiable {
    var id = UUID()
    var urlString: String?
    var title: String = "新标签页"
}

struct PendingDownload: Identifiable {
    var id: String { url.absoluteString }
    var url: URL
    var fileName: String
    var referer: URL?
}

@MainActor
final class BrowserModel: ObservableObject {
    @Published var addressText = ""
    @Published var pageTitle = ""
    @Published var currentURL: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var uaMode: BrowserUAMode
    @Published var hasPage = false
    @Published var sniffed: [SniffedLink] = []
    @Published var showSniff = false
    @Published var showHistory = false
    @Published var history: [BrowserHistoryItem] = []
    @Published var otaInfo: OTAResolver.ManifestInfo?
    @Published var pendingDownload: PendingDownload?
    /// 待处理的描述文件（.mobileconfig）地址。
    /// 商店类分发页常用描述文件取 UDID（超级签名流程）：
    /// 描述文件必须交给系统安装，下载成文件会断流程。
    @Published var pendingProfile: URL?
    @Published var resolving = false
    @Published var errorText: String?
    @Published var toastText: String?
    /// Bumped on 清除浏览数据 so SwiftUI builds a fresh
    /// WKWebView (the only way to drop the back/forward
    /// list and in-memory page state for real).
    @Published var webViewGeneration = 0
    @Published var tabs: [BrowserTab] = [BrowserTab()]
    @Published var selectedTab = 0
    @Published var showTabs = false

    weak var webView: WKWebView?
    var onDownloadStarted: (() -> Void)?
    /// WebView 还没创建时先存着（深链冷启动），创建后立即打开。
    var pendingURL: URL?

    private static let historyKey = "fluxgo.browserHistory"
    private var toastTask: Task<Void, Never>?

    /// 拦截的下载扩展名（导航到这些地址直接转下载）。
    static let downloadExtensions: Set<String> = [
        "ipa", "zip", "dmg", "pkg", "apk", "rar", "7z",
        "tar", "gz", "xz", "mobileconfig", "mp4", "mov",
        "mp3", "m4a", "deb", "exe", "msi", "iso"
    ]
    static let downloadMIMETypes: Set<String> = [
        "application/octet-stream",
        "application/zip",
        "application/x-zip-compressed",
        "application/x-apple-aspen-config",
        "application/vnd.android.package-archive",
        "application/x-apple-diskimage",
        "application/x-iso9660-image"
    ]

    init() {
        let stored = UserDefaults.standard.string(forKey: AppSettings.browserUAKey)
        uaMode = BrowserUAMode(rawValue: stored ?? "") ?? .iphone
        loadHistory()
        // Settings-page "清除浏览数据" clears history here
        // too, so both entries mean the same thing.
        NotificationCenter.default.addObserver(forName: .fluxGoClearHistory, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clearHistory() }
        }
    }

    // MARK: 导航

    func loadAddress() {
        let text = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if text.lowercased().hasPrefix("itms-services://") || text.lowercased().hasPrefix("itms://"),
           let url = URL(string: text) {
            handleInstallURL(url)
            return
        }
        let url: URL?
        if text.contains("://") {
            url = URL(string: text)
        } else if text.contains("."), !text.contains(" ") {
            url = URL(string: "https://" + text)
        } else {
            let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            url = URL(string: "https://www.baidu.com/s?wd=" + query)
        }
        guard let url else {
            errorText = "网址无效。"
            return
        }
        load(url)
    }

    func load(_ url: URL) {
        hasPage = true
        addressText = url.absoluteString
        if tabs.indices.contains(selectedTab) {
            tabs[selectedTab].urlString = url.absoluteString
        }
        if let webView {
            webView.load(URLRequest(url: url))
        } else {
            pendingURL = url
        }
    }

    // MARK: 标签页

    func syncTab(url: URL, title: String) {
        guard tabs.indices.contains(selectedTab) else { return }
        tabs[selectedTab].urlString = url.absoluteString
        if !title.isEmpty { tabs[selectedTab].title = title }
    }

    func newTab() {
        tabs.append(BrowserTab())
        selectedTab = tabs.count - 1
        showStartPage()
    }

    func selectTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedTab = index
        if let urlString = tabs[index].urlString, let url = URL(string: urlString) {
            load(url)
        } else {
            showStartPage()
        }
    }

    func closeTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let wasSelected = index == selectedTab
        tabs.remove(at: index)
        if tabs.isEmpty { tabs = [BrowserTab()] }
        if wasSelected {
            selectTab(min(index, tabs.count - 1))
        } else if index < selectedTab {
            selectedTab -= 1
        }
    }

    private func showStartPage() {
        hasPage = false
        currentURL = nil
        addressText = ""
        pageTitle = ""
        canGoBack = false
        canGoForward = false
        isLoading = false
        sniffed = []
        webView?.stopLoading()
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        if isLoading { webView?.stopLoading() } else { webView?.reload() }
    }

    func setUAMode(_ mode: BrowserUAMode) {
        uaMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: AppSettings.browserUAKey)
        applyUA()
        showToast("已切换为\(mode.title)模式")
        webView?.reload()
    }

    func applyUA() {
        guard let webView else { return }
        webView.customUserAgent = uaMode.userAgent
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        let script = """
        Object.defineProperty(navigator, 'platform', {get: function(){ return '\(uaMode.platform)'; }});
        Object.defineProperty(navigator, 'maxTouchPoints', {get: function(){ return \(uaMode.maxTouchPoints); }});
        """
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    // MARK: 下载拦截

    func handleInstallURL(_ url: URL) {
        guard let manifest = OTAResolver.manifestURL(fromInstallURL: url) else {
            errorText = OTAResolver.ResolveError.noManifestURL.errorDescription
            return
        }
        resolveManifest(manifest)
    }

    func resolveManifest(_ manifestURL: URL) {
        resolving = true
        let referer = currentURL
        Task { @MainActor in
            defer { resolving = false }
            do {
                let cookie = await cookieHeader(for: manifestURL)
                otaInfo = try await OTAResolver.resolve(manifestURL: manifestURL,
                                                        referer: referer,
                                                        cookieHeader: cookie,
                                                        browserUserAgent: uaMode.userAgent)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 描述文件：交给系统安装（打开 Safari 走系统描述文件流程），
    /// 装完回到本页刷新即可继续站点的 UDID 流程。
    func installProfile() {
        guard let url = pendingProfile else { return }
        pendingProfile = nil
        UIApplication.shared.open(url)
        showToast("已交给系统安装描述文件，装完回来刷新页面")
    }

    func downloadProfileAsFile() {
        guard let url = pendingProfile else { return }
        pendingProfile = nil
        confirmDownload(url: url, suggestedName: nil)
    }

    func confirmDownload(url: URL, suggestedName: String?) {
        let name = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? LinkParser.suggestedFileName(for: url)
        pendingDownload = PendingDownload(url: url, fileName: name, referer: currentURL)
    }

    func startDownload(_ pending: PendingDownload, manager: DownloadManager) {
        pendingDownload = nil
        Task { @MainActor in
            let headers = await downloadHeaders(for: pending.url, referer: pending.referer)
            manager.add(url: pending.url, fileName: pending.fileName, headers: headers)
            showToast("已开始下载：\(pending.fileName)")
            onDownloadStarted?()
        }
    }

    func startOTADownload(_ info: OTAResolver.ManifestInfo, manager: DownloadManager) {
        otaInfo = nil
        Task { @MainActor in
            let headers = await downloadHeaders(for: info.ipaURL, referer: info.manifestURL)
            manager.add(url: info.ipaURL, fileName: OTAResolver.ipaFileName(for: info), headers: headers)
            showToast("已开始下载：\(info.title)")
            onDownloadStarted?()
        }
    }

    /// 给引擎的请求头：浏览器 UA + Referer + 该域名的 Cookie，
    /// 与网页里点下载时的请求保持一致（部分站点按 Cookie/UA 放行）。
    func downloadHeaders(for url: URL, referer: URL?) async -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": uaMode.userAgent,
            "Accept-Language": "zh-CN,zh;q=0.9"
        ]
        if let referer {
            headers["Referer"] = referer.absoluteString
        }
        if let cookie = await cookieHeader(for: url) {
            headers["Cookie"] = cookie
        }
        return headers
    }

    /// 浏览器里该域名下的 Cookie 拼成请求头（清单拉取与引擎下载共用）。
    func cookieHeader(for url: URL) async -> String? {
        guard let webView, let host = url.host else { return nil }
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let pairs = cookies.filter { cookie in
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return host == domain || host.hasSuffix("." + domain)
        }.map { "\($0.name)=\($0.value)" }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    // MARK: 嗅探

    private var sniffGeneration = 0

    /// 页面加载完立即嗅探，并延迟再扫两次：
    /// SPA 类分发页（JS 动态渲染）的安装按钮常在加载后异步出现，
    /// 只在 didFinish 扫一次会漏。
    func sniffSoon() {
        sniffGeneration += 1
        let generation = sniffGeneration
        sniff(openSheet: false)
        Task { @MainActor in
            // Repeated passes: SPA install buttons render
            // late, and media resources only appear once
            // the page's video starts playing.
            for delay in [1_500_000_000, 2_500_000_000, 4_000_000_000, 6_000_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                guard generation == sniffGeneration else { return }
                sniff(openSheet: false)
            }
        }
    }

    func sniff(openSheet: Bool) {
        guard let webView else { return }
        webView.evaluateJavaScript(Self.sniffScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                var links: [SniffedLink] = []
                if let json = result as? String,
                   let data = json.data(using: .utf8),
                   let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
                    for entry in raw {
                        guard let urlString = entry["url"],
                              let url = URL(string: urlString),
                              let kind = Self.classify(url) else { continue }
                        links.append(SniffedLink(url: url, text: entry["text"] ?? "", kind: kind))
                    }
                }
                self.sniffed = links
                if openSheet {
                    self.showSniff = true
                }
            }
        }
    }

    static func classify(_ url: URL) -> String? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme.hasPrefix("itms") { return "安装链接" }
        guard scheme == "http" || scheme == "https" else { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "plist" { return "安装清单" }
        if ext == "mobileconfig" { return "描述文件" }
        if ext == "m3u8" { return "HLS 流" }
        if ["mp4", "mov", "m4v", "webm", "mkv"].contains(ext) { return "视频" }
        if ["mp3", "m4a", "aac", "ogg", "wav", "flac"].contains(ext) { return "音频" }
        if downloadExtensions.contains(ext) { return "直链" }
        return nil
    }

    private static let sniffScript = """
    (function(){
      var out=[]; var seen={};
      function add(u,t){ try{ var a=document.createElement('a'); a.href=u; var h=a.href;
        if(h && !seen[h]){ seen[h]=1; out.push({url:h, text:(t||'').trim().slice(0,80)}); } }catch(e){} }
      // Playing media first: currentSrc is the real stream.
      document.querySelectorAll('video, audio').forEach(function(v){
        if(v.currentSrc) add(v.currentSrc, '正在播放');
        if(v.src) add(v.src, '媒体');
        v.querySelectorAll('source[src]').forEach(function(s){ add(s.src, '媒体源'); });
      });
      document.querySelectorAll('a[href]').forEach(function(a){ add(a.href, a.innerText||a.textContent); });
      document.querySelectorAll('iframe[src]').forEach(function(f){ add(f.src, 'iframe'); });
      // Resources the page already fetched (streams show
      // up here after playback starts).
      try{ performance.getEntriesByType('resource').forEach(function(r){ add(r.name, '已加载资源'); }); }catch(e){}
      var html=document.documentElement.innerHTML;
      var re=/(itms-services:\\/\\/[^\\s"'<>]+|https?:\\/\\/[^\\s"'<>]+\\.(?:ipa|plist|zip|mobileconfig|mp4|m4v|mov|webm|mp3|m4a|m3u8)(?:\\?[^\\s"'<>]*)?)/gi;
      var m; while((m=re.exec(html))!==null){ add(m[1].replace(/&amp;/g,'&'), '页面源码'); }
      return JSON.stringify(out.slice(0,200));
    })()
    """

    // MARK: 历史

    func recordHistory(url: URL, title: String) {
        let item = BrowserHistoryItem(urlString: url.absoluteString, title: title.isEmpty ? (url.host ?? url.absoluteString) : title, date: Date())
        history.removeAll { $0.urlString == item.urlString }
        history.insert(item, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        saveHistory()
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    /// 清除浏览数据：历史 + 全部站点数据（Cookie、
    /// 缓存、本地存储）。抖音解析的访客 Cookie 存在
    /// 解析器自己的缓存里，不受影响。
    func clearBrowsingData() {
        clearHistory()
        sniffed = []
        webView?.stopLoading()
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // Fresh WKWebView: drops back/forward list,
                // in-memory cache and the current page, so
                // revisiting a site really starts clean.
                self.webViewGeneration += 1
                self.tabs = [BrowserTab()]
                self.selectedTab = 0
                self.currentURL = nil
                self.hasPage = false
                self.addressText = ""
                self.pageTitle = ""
                self.canGoBack = false
                self.canGoForward = false
                self.isLoading = false
                FluxLog.write("browser data cleared")
                self.showToast("已清除浏览数据")
            }
        }
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: Self.historyKey),
              let decoded = try? JSONDecoder().decode([BrowserHistoryItem].self, from: data) else { return }
        history = decoded
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    func showToast(_ text: String) {
        toastText = text
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { toastText = nil }
        }
    }
}

// MARK: - WebView 封装

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var model: BrowserModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Login flows (Tencent captcha, QQ/WeChat web
        // OAuth) call window.open from async callbacks;
        // the default (false) silently swallows them
        // and the login button looks dead.
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.attach(webView)
        model.webView = webView
        model.applyUA()
        if let pending = model.pendingURL {
            model.pendingURL = nil
            webView.load(URLRequest(url: pending))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let model: BrowserModel
        private var observations: [NSKeyValueObservation] = []

        init(model: BrowserModel) {
            self.model = model
        }

        func attach(_ webView: WKWebView) {
            observations = [
                webView.observe(\.estimatedProgress) { [weak self] view, _ in
                    Task { @MainActor in self?.model.progress = view.estimatedProgress }
                },
                webView.observe(\.canGoBack) { [weak self] view, _ in
                    Task { @MainActor in self?.model.canGoBack = view.canGoBack }
                },
                webView.observe(\.canGoForward) { [weak self] view, _ in
                    Task { @MainActor in self?.model.canGoForward = view.canGoForward }
                },
                webView.observe(\.url) { [weak self] view, _ in
                    Task { @MainActor in
                        self?.model.currentURL = view.url
                        if let url = view.url, url.scheme == "http" || url.scheme == "https" {
                            self?.model.addressText = url.absoluteString
                        }
                    }
                },
                webView.observe(\.title) { [weak self] view, _ in
                    Task { @MainActor in self?.model.pageTitle = view.title ?? "" }
                },
                webView.observe(\.isLoading) { [weak self] view, _ in
                    Task { @MainActor in self?.model.isLoading = view.isLoading }
                }
            ]
        }

        // MARK: 导航拦截

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme.hasPrefix("itms") {
                decisionHandler(.cancel)
                Task { @MainActor in model.handleInstallURL(url) }
                return
            }
            if scheme == "http" || scheme == "https" {
                let ext = url.pathExtension.lowercased()
                if ext == "plist" {
                    decisionHandler(.cancel)
                    Task { @MainActor in model.resolveManifest(url) }
                    return
                }
                if ext == "mobileconfig" {
                    decisionHandler(.cancel)
                    Task { @MainActor in model.pendingProfile = url }
                    return
                }
                if BrowserModel.downloadExtensions.contains(ext) {
                    decisionHandler(.cancel)
                    Task { @MainActor in model.confirmDownload(url: url, suggestedName: nil) }
                    return
                }
                if navigationAction.targetFrame == nil {
                    decisionHandler(.cancel)
                    webView.load(navigationAction.request)
                    return
                }
                decisionHandler(.allow)
                return
            }
            if scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "javascript" {
                decisionHandler(.allow)
                return
            }
            // App 外跳：交给系统打开对应 App。不能用
            // canOpenURL 把关——未声明的 scheme 会被
            // 静默吞掉，登录按钮看起来没反应。
            decisionHandler(.cancel)
            if Self.isLoginSDKWake(url) {
                // QQ/微信 SDK 唤醒（opensdk/oauth）从
                // 第三方 WebView 发起必被对方 App 按
                // 包名拒绝（「当前应用不支持」/「环境
                // 不支持」）。拦下后页面自动回退到
                // 扫码/账号/短信网页登录，Cookie 正常落盘。
                FluxLog.write("browser scheme blocked login-sdk-wake: \(scheme)")
                return
            }
            FluxLog.write("browser scheme open: \(scheme)")
            UIApplication.shared.open(url, options: [:]) { ok in
                FluxLog.write("browser scheme open result scheme=\(scheme) ok=\(ok)")
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            guard let url = navigationResponse.response.url else {
                decisionHandler(.allow)
                return
            }
            let ext = url.pathExtension.lowercased()
            if ext == "plist" {
                decisionHandler(.cancel)
                Task { @MainActor in model.resolveManifest(url) }
                return
            }
            if ext == "mobileconfig" || navigationResponse.response.mimeType?.lowercased() == "application/x-apple-aspen-config" {
                decisionHandler(.cancel)
                Task { @MainActor in model.pendingProfile = url }
                return
            }
            var suggestedName: String?
            if let http = navigationResponse.response as? HTTPURLResponse,
               let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
               disposition.lowercased().contains("attachment") {
                suggestedName = Self.fileName(fromDisposition: disposition)
                decisionHandler(.cancel)
                Task { @MainActor in model.confirmDownload(url: url, suggestedName: suggestedName) }
                return
            }
            let mime = navigationResponse.response.mimeType?.lowercased() ?? ""
            if BrowserModel.downloadMIMETypes.contains(mime) || !navigationResponse.canShowMIMEType {
                decisionHandler(.cancel)
                Task { @MainActor in model.confirmDownload(url: url, suggestedName: suggestedName) }
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let host = webView.url?.host?.lowercased(),
               host.contains("tencent.com") || host.contains("qq.com") || host.contains("weixin") {
                Task { @MainActor in
                    let cookies = await MediaHTTP.browserCookies(for: "tencent.com")
                    FluxLog.write("browser login cookies host=\(host) count=\(cookies.count) hy_token=\(cookies["hy_token"] != nil)")
                }
            }
            Task { @MainActor in
                model.hasPage = true
                if let url = webView.url, url.scheme == "http" || url.scheme == "https" {
                    model.recordHistory(url: url, title: webView.title ?? "")
                    model.syncTab(url: url, title: webView.title ?? "")
                }
                model.sniffSoon()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            // 被拦截取消的导航会报 cancelled / frame load interrupted，不是真错误。
            if nsError.code == NSURLErrorCancelled || nsError.code == 102 { return }
            Task { @MainActor in model.errorText = error.localizedDescription }
        }

        private static func fileName(fromDisposition disposition: String) -> String? {
            // filename*=UTF-8''name.ipa 或 filename="name.ipa"
            if let range = disposition.range(of: "filename*=", options: .caseInsensitive) {
                var tail = String(disposition[range.upperBound...])
                if let semi = tail.firstIndex(of: ";") { tail = String(tail[..<semi]) }
                tail = tail.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                if let idx = tail.range(of: "''") {
                    tail = String(tail[idx.upperBound...])
                }
                return tail.removingPercentEncoding ?? tail
            }
            if let range = disposition.range(of: "filename=", options: .caseInsensitive) {
                var tail = String(disposition[range.upperBound...])
                if let semi = tail.firstIndex(of: ";") { tail = String(tail[..<semi]) }
                return tail.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            }
            return nil
        }

        // MARK: UI 代理

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Real popup: OAuth/captcha flows talk back
            // through window.opener and close themselves
            // with window.close — loading the popup in
            // the opener view breaks that chain and the
            // login hangs. The child shares the default
            // data store, so login cookies land where
            // the parsers read them.
            let child = WKWebView(frame: .zero, configuration: configuration)
            child.navigationDelegate = self
            child.uiDelegate = self
            child.allowsBackForwardNavigationGestures = true
            let popup = PopupViewController(webView: child)
            popup.modalPresentationStyle = .fullScreen
            popup.onClose = { [weak popup] in popup?.dismiss(animated: true) }
            popupWebView = child
            Self.topViewController()?.present(popup, animated: true)
            if let url = navigationAction.request.url,
               url.scheme == "http" || url.scheme == "https" {
                DispatchQueue.main.async {
                    if child.url == nil { child.load(URLRequest(url: url)) }
                }
            }
            FluxLog.write("browser popup opened: \(navigationAction.request.url?.host ?? "-")")
            return child
        }

        func webViewDidClose(_ webView: WKWebView) {
            guard webView === popupWebView else { return }
            popupWebView = nil
            Self.topViewController()?.dismiss(animated: true)
            FluxLog.write("browser popup closed by page")
        }

        private var popupWebView: WKWebView?

        /// QQ/WeChat SDK wake schemes fired by web
        /// login pages. The target apps reject SDK
        /// wakes whose source bundle is not the
        /// registered app, so these must not leave
        /// the WebView; the page then falls back to
        /// QR / account / SMS web login.
        private static func isLoginSDKWake(_ url: URL) -> Bool {
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme.hasPrefix("mqqopensdk") { return true }
            let text = url.absoluteString.lowercased()
            if scheme == "mqqapi" && text.contains("opensdk") { return true }
            if (scheme == "weixin" || scheme == "wechat" || scheme.hasPrefix("wx"))
                && text.contains("oauth") { return true }
            return false
        }

        func webView(_ webView: WKWebView,
                     contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            guard let link = elementInfo.linkURL else {
                completionHandler(nil)
                return
            }
            let config = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var actions: [UIAction] = []
                let scheme = link.scheme?.lowercased() ?? ""
                if scheme.hasPrefix("itms") {
                    actions.append(UIAction(title: "解析安装链接", image: UIImage(systemName: "arrow.down.app")) { _ in
                        Task { @MainActor in self?.model.handleInstallURL(link) }
                    })
                } else if BrowserModel.classify(link) != nil {
                    actions.append(UIAction(title: "下载此链接", image: UIImage(systemName: "arrow.down.circle")) { _ in
                        Task { @MainActor in
                            if link.pathExtension.lowercased() == "plist" {
                                self?.model.resolveManifest(link)
                            } else if link.pathExtension.lowercased() == "mobileconfig" {
                                self?.model.pendingProfile = link
                            } else {
                                self?.model.confirmDownload(url: link, suggestedName: nil)
                            }
                        }
                    })
                }
                actions.append(UIAction(title: "打开链接", image: UIImage(systemName: "safari")) { _ in
                    Task { @MainActor in self?.model.load(link) }
                })
                actions.append(UIAction(title: "复制链接", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = link.absoluteString
                })
                return UIMenu(children: actions)
            }
            completionHandler(config)
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            presentAlert(title: nil, message: message, actions: [("好", .default, { completionHandler() })])
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            presentAlert(title: nil, message: message, actions: [
                ("取消", .cancel, { completionHandler(false) }),
                ("好", .default, { completionHandler(true) })
            ])
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            guard let presenter = Self.topViewController() else {
                completionHandler(nil)
                return
            }
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            presenter.present(alert, animated: true)
        }

        private func presentAlert(title: String?, message: String, actions: [(String, UIAlertAction.Style, () -> Void)]) {
            guard let presenter = Self.topViewController() else {
                actions.first?.2()
                return
            }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            for (label, style, handler) in actions {
                alert.addAction(UIAlertAction(title: label, style: style) { _ in handler() })
            }
            presenter.present(alert, animated: true)
        }

        private static func topViewController() -> UIViewController? {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            return top
        }
    }
}


/// Hosts a window.open popup web view (OAuth /
/// captcha). Full-screen with a close bar; the page
/// can also dismiss itself via window.close.
private final class PopupViewController: UIViewController {
    private let webView: WKWebView
    var onClose: (() -> Void)?

    init(webView: WKWebView) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let bar = UIView()
        bar.backgroundColor = .secondarySystemBackground
        let close = UIButton(type: .system)
        close.setTitle("完成", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        bar.addSubview(close)
        view.addSubview(bar)
        view.addSubview(webView)
        bar.translatesAutoresizingMaskIntoConstraints = false
        close.translatesAutoresizingMaskIntoConstraints = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            close.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    @objc private func closeTapped() {
        if let onClose { onClose() } else { dismiss(animated: true) }
    }
}

// MARK: - 浏览器页

struct BrowserView: View {
    @EnvironmentObject private var manager: DownloadManager
    @ObservedObject var model: BrowserModel
    /// Tuck the browser back behind the downloads page.
    var onClose: () -> Void = {}
    @FocusState private var addressFocused: Bool
    @State private var showClearConfirm = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                BrowserWebView(model: model)
                    .id(model.webViewGeneration)
                if !model.hasPage {
                    startPage
                }
                if model.resolving {
                    resolvingOverlay
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.hasPage && !model.sniffed.isEmpty {
                    Button {
                        model.sniff(openSheet: true)
                    } label: {
                        VStack(spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 56, height: 56)
                                    .overlay {
                                        Image(systemName: FluxSymbol.name("waveform.path.ecg.magnifyingglass", fallback: "magnifyingglass"))
                                            .font(.system(size: 24, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                                Text("\(model.sniffed.count)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 4, y: -4)
                            }
                            Text("资源")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 12)
                    .accessibilityLabel("发现的资源 \(model.sniffed.count) 个")
                }
            }
            bottomBar
        }
        .navigationTitle(model.pageTitle.isEmpty ? "浏览器" : model.pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if let toast = model.toastText {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toastText)
        .sheet(item: $model.otaInfo) { info in
            OTASheet(info: info) {
                model.startOTADownload(info, manager: manager)
            }
        }
        .sheet(isPresented: $model.showSniff) {
            sniffSheet
        }
        .sheet(isPresented: $model.showHistory) {
            historySheet
        }
        .sheet(isPresented: $model.showTabs) {
            tabSheet
        }
        .confirmationDialog("下载此文件？",
                            isPresented: Binding(get: { model.pendingDownload != nil },
                                                 set: { if !$0 { model.pendingDownload = nil } }),
                            titleVisibility: .visible) {
            if let pending = model.pendingDownload {
                Button("下载 \(pending.fileName)") {
                    model.startDownload(pending, manager: manager)
                }
                Button("复制链接") {
                    UIPasteboard.general.string = pending.url.absoluteString
                    model.pendingDownload = nil
                }
            }
            Button("取消", role: .cancel) { model.pendingDownload = nil }
        } message: {
            if let pending = model.pendingDownload {
                Text(pending.url.absoluteString)
            }
        }
        .confirmationDialog("这是描述文件",
                            isPresented: Binding(get: { model.pendingProfile != nil },
                                                 set: { if !$0 { model.pendingProfile = nil } }),
                            titleVisibility: .visible) {
            Button("安装描述文件") { model.installProfile() }
            Button("下载文件") { model.downloadProfileAsFile() }
            Button("取消", role: .cancel) { model.pendingProfile = nil }
        } message: {
            Text("分发站常用描述文件获取设备 UDID。安装后回到本页刷新，即可继续下载。")
        }
        .confirmationDialog("清除浏览数据？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) { model.clearBrowsingData() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除 Cookie、缓存和浏览历史，网站登录状态会失效。")
        }
        .alert("出错了", isPresented: Binding(get: { model.errorText != nil },
                                              set: { if !$0 { model.errorText = nil } })) {
            Button("好", role: .cancel) { model.errorText = nil }
        } message: {
            Text(model.errorText ?? "")
        }
    }

    /// Edge-style top: square-rounded address bar with
    /// refresh inside, teal progress line under it, then
    /// an action row — prominent 回到下载页面 on the
    /// left, history / clear / device-mode menu right.
    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: model.currentURL?.scheme == "https" ? "lock.fill" : "globe")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if addressFocused {
                    TextField("输入网址或搜索", text: $model.addressText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .focused($addressFocused)
                        .onSubmit {
                            model.loadAddress()
                            addressFocused = false
                        }
                    if !model.addressText.isEmpty {
                        Button {
                            model.addressText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除输入")
                    }
                } else {
                    Button { addressFocused = true } label: {
                        Text(model.currentURL?.host ?? "输入网址或搜索")
                            .lineLimit(1)
                            .foregroundStyle(model.currentURL == nil ? Color.secondary : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("地址栏")
                }
                Button { model.reload() } label: {
                    Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isLoading ? "停止加载" : "刷新")
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 8)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Color.clear
                    if model.isLoading {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(24, geo.size.width * model.progress), height: 2.5)
                    }
                }
            }
            .frame(height: 2.5)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .animation(.easeOut(duration: 0.2), value: model.progress)

            actionRow
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button { onClose() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.bold))
                    Text("回到下载页面")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到下载页面")
            Spacer()
            Button { model.showHistory = true } label: {
                Image(systemName: FluxSymbol.name("clock.arrow.circlepath", fallback: "clock"))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("历史记录")
            Button(role: .destructive) { showClearConfirm = true } label: {
                Image(systemName: "trash")
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除浏览数据")
            modeMenu
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Single current-mode button; tapping opens a menu
    /// to pick 苹果 / 桌面 / 安卓 (Jonny 2026-12-21).
    private var modeMenu: some View {
        Menu {
            ForEach(BrowserUAMode.allCases) { mode in
                Button {
                    model.setUAMode(mode)
                } label: {
                    if model.uaMode == mode {
                        Label(mode.shortTitle, systemImage: "checkmark")
                    } else {
                        Text(mode.shortTitle)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                model.uaMode.icon
                    .frame(width: 18, height: 18)
                Text(model.uaMode.shortTitle)
                    .font(.footnote.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .fluxGlassCapsule(tint: Color.accentColor.opacity(0.15), interactive: true)
        }
        .accessibilityLabel("设备模式：\(model.uaMode.title)")
    }

    /// Edge-style bottom toolbar: five labeled items,
    /// the center 下载 button is a teal filled circle
    /// back to the downloads page.
    private var bottomBar: some View {
        HStack(spacing: 0) {
            toolbarItem(icon: "chevron.left", label: "后退", enabled: model.canGoBack) { model.goBack() }
            toolbarItem(icon: "chevron.right", label: "前进", enabled: model.canGoForward) { model.goForward() }
            Button { onClose() } label: {
                VStack(spacing: 3) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.accentColor, in: Circle())
                    Text("下载")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到下载页面")
            Button { model.showTabs = true } label: {
                VStack(spacing: 3) {
                    Text("\(model.tabs.count)")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 22, height: 22)
                        .overlay {
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(Color.primary.opacity(0.7), lineWidth: 1.5)
                        }
                        .frame(height: 44)
                    Text("标签")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("标签页，共 \(model.tabs.count) 个")
            Menu {
                Button { model.showHistory = true } label: {
                    Label("历史记录", systemImage: "clock")
                }
                Button { model.sniff(openSheet: true) } label: {
                    Label("发现的资源", systemImage: "magnifyingglass")
                }
                .disabled(!model.hasPage)
                if let url = model.currentURL {
                    Button {
                        UIPasteboard.general.string = url.absoluteString
                        model.showToast("已复制链接")
                    } label: {
                        Label("复制当前链接", systemImage: "doc.on.doc")
                    }
                }
                Button(role: .destructive) { showClearConfirm = true } label: {
                    Label("清除浏览数据", systemImage: "trash")
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 20))
                        .frame(height: 44)
                    Text("菜单")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("菜单")
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(.bar)
    }

    private func toolbarItem(icon: String, label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .frame(height: 44)
                Text(label)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private var tabSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        tabCard(index: index, tab: tab)
                    }
                    Button {
                        model.newTab()
                        model.showTabs = false
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                            Text("新标签页")
                                .font(.footnote.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 110)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .navigationTitle("标签页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { model.showTabs = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func tabCard(index: Int, tab: BrowserTab) -> some View {
        let selected = index == model.selectedTab
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.closeTab(index)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭标签页")
            }
            Text(tab.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
            Text(tab.urlString.flatMap { URL(string: $0)?.host } ?? "空白页")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectTab(index)
            model.showTabs = false
        }
    }

    private var startPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("浏览器")
                        .font(.title2.weight(.bold))
                    Text("打开 IPA 分发站，点「安装」会被拦截并解析出真实下载链接。站点按设备给不同页面时，用顶部模式按钮切换苹果 / 桌面 / 安卓模式。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !model.history.isEmpty {
                    Text("最近访问")
                        .font(.subheadline.weight(.semibold))
                    ForEach(model.history.prefix(8)) { item in
                        Button {
                            if let url = URL(string: item.urlString) { model.load(url) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "globe").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).lineLimit(1).foregroundStyle(.primary)
                                    Text(item.urlString).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemBackground))
    }

    private var resolvingOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("正在解析安装链接…").font(.footnote)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var sniffSheet: some View {
        NavigationStack {
            List {
                if model.sniffed.isEmpty {
                    Text("还没有发现资源。播放网页里的视频后，这里会列出可下载的媒体；也可以先点站点的下载/安装按钮。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.sniffed) { link in
                    Button {
                        model.showSniff = false
                        if link.kind == "安装链接" {
                            model.handleInstallURL(link.url)
                        } else if link.kind == "安装清单" {
                            model.resolveManifest(link.url)
                        } else if link.kind == "描述文件" {
                            model.pendingProfile = link.url
                        } else if link.kind == "HLS 流" {
                            // Playlist only — route through
                            // the platform resolver when the
                            // page is a known platform.
                            if MediaPlatform.detect(model.currentURL ?? link.url) != nil, let page = model.currentURL {
                                manager.routeSmart(url: page)
                            } else {
                                model.confirmDownload(url: link.url, suggestedName: nil)
                            }
                        } else {
                            model.confirmDownload(url: link.url, suggestedName: nil)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(link.kind)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                if !link.text.isEmpty {
                                    Text(link.text).font(.footnote).lineLimit(1)
                                }
                            }
                            Text(link.url.absoluteString)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .navigationTitle("发现的资源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { model.showSniff = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                ForEach(model.history) { item in
                    Button {
                        model.showHistory = false
                        if let url = URL(string: item.urlString) { model.load(url) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).lineLimit(1).foregroundStyle(.primary)
                            Text(item.urlString).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .onDelete { offsets in
                    model.history.remove(atOffsets: offsets)
                    model.clearHistorySave()
                }
            }
            .navigationTitle("历史记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !model.history.isEmpty {
                        Button("清空记录", role: .destructive) { model.clearHistory() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { model.showHistory = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension BrowserModel {
    func clearHistorySave() {
        // 删除单条后落盘（clearHistory 已处理全清）。
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: "fluxgo.browserHistory")
        }
    }
}

// MARK: - OTA 确认页

struct OTASheet: View {
    let info: OTAResolver.ManifestInfo
    var onDownload: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let iconURL = info.iconURL {
                    AsyncImage(url: iconURL) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        RoundedRectangle(cornerRadius: 18)
                            .fill(Color(.secondarySystemBackground))
                            .overlay { Image(systemName: "app").foregroundStyle(.secondary) }
                    }
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color(.secondarySystemBackground))
                        .frame(width: 84, height: 84)
                        .overlay { Image(systemName: "app").foregroundStyle(.secondary) }
                }
                VStack(spacing: 6) {
                    Text(info.title).font(.title3.weight(.semibold))
                    if let version = info.version {
                        Text("版本 \(version)").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let bundleID = info.bundleID {
                        Text(bundleID).font(.caption).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("IPA 直链").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(info.ipaURL.absoluteString)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                Button {
                    onDownload()
                    dismiss()
                } label: {
                    Label("下载 IPA", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)

                Button("复制直链") {
                    UIPasteboard.general.string = info.ipaURL.absoluteString
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("安装链接已解析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
