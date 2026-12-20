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
            // Image-only providers (cover thumbnails riding
            // along with a text share) carry no link: skip
            // them instead of letting them hide the extension.
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               !provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               !provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                continue
            }
            group.enter()
            Self.loadPayload(from: provider) { urls, text in
                lock.lock()
                urlResults[index] = urls
                textResults[index] = text
                lock.unlock()
                group.leave()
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
                self.detailLabel.text = "未识别到链接"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.finish() }
                return
            }

            // Primary channel: the payload rides the open
            // URL itself. The app-group queue alone is not
            // reliable under sideload re-signing (the group
            // ID gets remapped per team, so the extension's
            // suite and the app's suite diverge and the
            // queue reads empty). The queue is written only
            // if the open fails, so a successful open never
            // routes the same share twice.
            self.detailLabel.text = self.summaryText(links: links, text: queue.first?.type == "text" ? queue.first?.value : nil)
            self.openMainApp(queue: queue)
        }
    }

    /// Loads one provider's payload, trying URL, then
    /// text flavours, then every registered type, so
    /// rich-text / data / attributed-string shares are
    /// not dropped silently.
    private static func loadPayload(from provider: NSItemProvider,
                                    completion: @escaping ([URL], String?) -> Void) {
        func coerce(_ item: NSSecureCoding?) -> ([URL], String?) {
            if let url = item as? URL {
                return ([url], nil)
            }
            if let attributed = item as? NSAttributedString {
                let text = attributed.string
                return (extractURLs(from: text), text)
            }
            if let text = item as? String {
                return (extractURLs(from: text), text)
            }
            if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
                return (extractURLs(from: text), text)
            }
            return ([], nil)
        }

        var candidates: [String] = []
        for type in [UTType.url, UTType.text, UTType.plainText] {
            if provider.hasItemConformingToTypeIdentifier(type.identifier) {
                candidates.append(type.identifier)
            }
        }
        for identifier in provider.registeredTypeIdentifiers
        where !candidates.contains(identifier) && identifier != UTType.image.identifier {
            candidates.append(identifier)
        }
        guard !candidates.isEmpty else {
            completion([], nil)
            return
        }

        func attempt(_ index: Int) {
            guard index < candidates.count else {
                completion([], nil)
                return
            }
            provider.loadItem(forTypeIdentifier: candidates[index]) { item, _ in
                let (urls, text) = coerce(item)
                if !urls.isEmpty || (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) {
                    completion(urls, text)
                } else {
                    attempt(index + 1)
                }
            }
        }
        attempt(0)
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

    private func openMainApp(queue: [SharedItem]) {
        var components = URLComponents()
        components.scheme = "fluxgo"
        components.host = "add"
        components.queryItems = queue.map { item in
            URLQueryItem(name: item.type == "text" ? "text" : "url", value: item.value)
        }
        // Overlong payloads fall back to the parked queue.
        guard let url = components.url, url.absoluteString.count <= 8000 else {
            enqueue(queue)
            open(url: URL(string: "fluxgo://add")!, queue: queue, parked: true)
            return
        }
        open(url: url, queue: queue, parked: false)
    }

    /// Opens the host app. `extensionContext.open` does
    /// not reliably bring the containing app forward from
    /// a share extension, so walk the responder chain to
    /// the UIApplication and open through it (the proven
    /// share-extension route), with extensionContext as
    /// the fallback. Complete only after the open
    /// resolves: finishing first can dismiss the
    /// extension before the app actually comes forward.
    private func open(url: URL, queue: [SharedItem], parked: Bool) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:]) { [weak self] success in
                    guard let self else { return }
                    if success {
                        self.finish()
                    } else {
                        self.openViaExtensionContext(url, queue: queue, parked: parked)
                    }
                }
                return
            }
            responder = current.next
        }
        openViaExtensionContext(url, queue: queue, parked: parked)
    }

    private func openViaExtensionContext(_ url: URL, queue: [SharedItem], parked: Bool) {
        extensionContext?.open(url) { [weak self] success in
            guard let self else { return }
            if success {
                self.finish()
            } else {
                // Last resort: park the payload so the
                // next manual open still processes it.
                if !parked { self.enqueue(queue) }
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
