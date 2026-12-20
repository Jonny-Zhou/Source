import UIKit
import UniformTypeIdentifiers

/// One shared payload parked for the main app.
/// `type` is "url" (route it) or "text" (search it).
/// Mirrored in DownloadManager — keep the shape in sync.
struct SharedItem: Codable {
    var type: String
    var value: String
}

/// Receives shared links/text from other apps, parks
/// them in the app-group queue, then opens FluxGo,
/// which drains the queue and routes every link:
/// direct file links download, platform video links
/// parse, webpages open in the browser (which sniffs
/// out the real download), install links resolve to
/// their IPA, plain text becomes a web search.
final class ShareViewController: UIViewController {
    static let appGroup = "group.com.jonny.fluxgo"
    static let pendingQueueKey = "fluxgo.pendingQueue"
    static let maxLinks = 10

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let icon = UIImageView(image: UIImage(systemName: "arrow.down.circle.fill"))
        icon.tintColor = UIColor(red: 0.07, green: 0.68, blue: 0.65, alpha: 1)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "FluxGo"
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.text = "正在识别链接…"
        detailLabel.font = .systemFont(ofSize: 14)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 3
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [icon, titleLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])

        handleShare()
    }

    // MARK: Intake

    private func handleShare() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish()
            return
        }
        // Keep attachment order so the queue matches what
        // the user shared; results land by index.
        var providers: [NSItemProvider] = []
        for item in items {
            providers.append(contentsOf: item.attachments ?? [])
        }
        guard !providers.isEmpty else {
            finish()
            return
        }

        let group = DispatchGroup()
        var urlResults: [Int: [URL]] = [:]
        var textResults: [Int: String] = [:]
        let lock = NSLock()

        for (index, provider) in providers.enumerated() {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                    var urls: [URL] = []
                    if let url = item as? URL {
                        urls = [url]
                    } else if let text = item as? String {
                        urls = Self.extractURLs(from: text)
                    } else if let data = item as? Data,
                              let text = String(data: data, encoding: .utf8) {
                        urls = Self.extractURLs(from: text)
                    }
                    lock.lock(); urlResults[index] = urls; lock.unlock()
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.text.identifier) { item, _ in
                    var text: String?
                    if let string = item as? String {
                        text = string
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    }
                    lock.lock(); textResults[index] = text; lock.unlock()
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            var links: [URL] = []
            var seen = Set<String>()
            func add(_ url: URL) {
                if seen.insert(url.absoluteString).inserted, links.count < Self.maxLinks {
                    links.append(url)
                }
            }
            var plainText: String?
            for index in providers.indices {
                for url in urlResults[index] ?? [] { add(url) }
                if let text = textResults[index] {
                    for url in Self.extractURLs(from: text) { add(url) }
                    if plainText == nil {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { plainText = trimmed }
                    }
                }
            }

            var queue: [SharedItem] = links.map { SharedItem(type: "url", value: $0.absoluteString) }
            if queue.isEmpty, let plainText {
                queue = [SharedItem(type: "text", value: String(plainText.prefix(200)))]
            }
            guard !queue.isEmpty else {
                self.finish()
                return
            }

            self.enqueue(queue)
            self.detailLabel.text = self.summaryText(links: links, text: queue.first?.type == "text" ? queue.first?.value : nil)
            self.openMainApp()
        }
    }

    /// Appends to the app-group queue (never overwrites:
    /// two shares in a row must both survive).
    private func enqueue(_ items: [SharedItem]) {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return }
        var queue: [SharedItem] = []
        if let data = defaults.data(forKey: Self.pendingQueueKey),
           let existing = try? JSONDecoder().decode([SharedItem].self, from: data) {
            queue = existing
        }
        queue.append(contentsOf: items)
        if let data = try? JSONEncoder().encode(queue) {
            defaults.set(data, forKey: Self.pendingQueueKey)
        }
        defaults.synchronize()
    }

    private func openMainApp() {
        guard let url = URL(string: "fluxgo://add") else {
            finish()
            return
        }
        // Complete only after the open resolves: finishing
        // first can dismiss the extension before the app
        // actually comes forward. The queue is already
        // parked, so even a failed open loses nothing —
        // FluxGo drains it on next foreground.
        extensionContext?.open(url) { [weak self] success in
            guard let self else { return }
            if success {
                self.finish()
            } else {
                self.detailLabel.text = "已保存，打开 FluxGo 即可处理"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.finish() }
            }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        extensionContext?.completeRequest(returningItems: nil)
    }

    // MARK: Display hint (app re-classifies for real)

    private func summaryText(links: [URL], text: String?) -> String {
        if let text {
            return "将搜索：\(text)"
        }
        guard let first = links.first else { return "正在发送到 FluxGo…" }
        let host = first.host ?? first.absoluteString
        if links.count > 1 {
            return "\(links.count) 个链接 · 正在发送到 FluxGo…"
        }
        return "\(host)\n\(Self.routeHint(for: first))"
    }

    /// Lightweight mirror of the app's SmartRouter for
    /// the one-line hint only; routing itself happens
    /// in FluxGo with the full rules.
    private static func routeHint(for url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "itms-services" || scheme == "itms" { return "安装链接 · 将解析真实下载地址" }
        let host = url.host?.lowercased() ?? ""
        let parseSuffixes = [
            "douyin.com", "iesdouyin.com",
            "kuaishou.com", "gifshow.com",
            "xiaohongshu.com", "xhslink.com", "xhslink.cn",
            "bilibili.com", "b23.tv",
            "weibo.com", "weibo.cn", "t.cn",
            "x.com", "twitter.com", "t.co",
            "instagram.com",
            "youtube.com", "youtu.be",
            "ixigua.com", "weishi.qq.com",
        ]
        if parseSuffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return "视频链接 · 将解析下载"
        }
        let directExtensions: Set<String> = [
            "ipa", "zip", "rar", "7z", "tar", "gz", "xz", "bz2",
            "apk", "dmg", "pkg", "exe", "msi", "deb", "iso",
            "mp4", "mov", "mkv", "avi", "m4v", "webm", "flv", "ts",
            "mp3", "m4a", "wav", "flac", "aac", "ogg",
            "jpg", "jpeg", "png", "gif", "heic", "webp", "bmp",
            "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
            "txt", "md", "epub", "csv", "mobileconfig",
        ]
        if directExtensions.contains(url.pathExtension.lowercased()) {
            return "下载链接 · 将直接下载"
        }
        return "网页链接 · 将打开识别"
    }

    // MARK: Link extraction (mirrors LinkParser)

    /// Every http(s)/itms link in the text, in order,
    /// deduped. Share text from video apps wraps the
    /// link in prose; install links use itms-services,
    /// which NSDataDetector does not know.
    private static func extractURLs(from text: String) -> [URL] {
        var results: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL?) {
            guard let url, seen.insert(url.absoluteString).inserted else { return }
            results.append(url)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["http", "https", "itms-services", "itms"].contains(scheme) {
            add(url)
        }
        if let regex = try? NSRegularExpression(pattern: #"itms(?:-services)?://[^\s"'<>]+"#, options: [.caseInsensitive]) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for match in regex.matches(in: trimmed, range: range) {
                if let r = Range(match.range, in: trimmed) {
                    add(URL(string: String(trimmed[r])))
                }
            }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for match in detector.matches(in: trimmed, range: range) {
                guard let url = match.url,
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else { continue }
                add(url)
            }
        }
        return results
    }
}
