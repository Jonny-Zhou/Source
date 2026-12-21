import UIKit
import UniformTypeIdentifiers

/// One shared payload parked for the main app.
/// `type` is "file" (value = file name inside the app-group
/// SourceBoxShareInbox folder), "url" or "text" (value = raw
/// string for the main app's link parser).
/// Mirrored in ShareInbox.swift — keep the shape in sync.
struct SharedItem: Codable {
    var type: String
    var value: String
}

/// Receives IPA files and links shared from other apps,
/// parks them in the app-group inbox + queue, then opens
/// SourceBox, which drains the queue onto the downloads page:
/// files enter the batch import-install queue, links go
/// through link download (source links are added as sources).
/// APK files are no longer received (1.0.70); APK links
/// still queue as download-only link downloads.
final class ShareViewController: UIViewController {
    static let appGroup = "group.app.reiko.zeus"
    static let pendingQueueKey = "sourcebox.shareQueue"
    static let inboxFolder = "SourceBoxShareInbox"
    static let maxFiles = 20
    static let maxLinks = 10

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let icon = UIImageView(image: UIImage(systemName: "shippingbox.fill"))
        icon.tintColor = UIColor(red: 0.05, green: 0.49, blue: 0.53, alpha: 1)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "SourceBox"
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.text = "正在接收…"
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
        var providers: [NSItemProvider] = []
        for item in items {
            providers.append(contentsOf: item.attachments ?? [])
        }
        guard !providers.isEmpty else {
            finish()
            return
        }

        let group = DispatchGroup()
        var fileResults: [Int: String] = [:]
        var urlResults: [Int: [URL]] = [:]
        var textResults: [Int: String] = [:]
        let lock = NSLock()

        for (index, provider) in providers.enumerated() {
            // Classification order matters (1.0.58): a real
            // file (fileURL) is a file; a web URL is a link
            // even when its provider also conforms to the
            // generic public.data — the old fileURL||data
            // first branch swallowed such links (parkFile
            // rejected them as non-IPA and the link was
            // never queued). Generic data (in-memory files
            // without a file URL) still goes through the
            // file path, after URLs.
            func loadFile() {
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: UTType.data.identifier) { [weak self] url, _ in
                    var parked: String?
                    if let url, let self {
                        parked = self.parkFile(at: url, suggestedName: provider.suggestedName)
                    }
                    lock.lock(); fileResults[index] = parked; lock.unlock()
                    group.leave()
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                loadFile()
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier) { [weak self] item, _ in
                    var urls: [URL] = []
                    var parked: String?
                    if let url = item as? URL {
                        if url.isFileURL {
                            // A file shared as a URL item is
                            // still a file: park it locally
                            // instead of queueing a file://
                            // "link" the main app would reject.
                            // Direct copy can be sandbox-blocked
                            // for another app's container; fall
                            // back to loadFileRepresentation.
                            parked = self?.parkFile(at: url, suggestedName: provider.suggestedName)
                            if parked == nil {
                                loadFile()
                            }
                        } else {
                            urls = [url]
                        }
                    } else if let text = item as? String {
                        urls = Self.extractURLs(from: text)
                    } else if let data = item as? Data,
                              let text = String(data: data, encoding: .utf8) {
                        urls = Self.extractURLs(from: text)
                    }
                    lock.lock()
                    urlResults[index] = urls
                    if let parked { fileResults[index] = parked }
                    lock.unlock()
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                loadFile()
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
            var queue: [SharedItem] = []
            var seen = Set<String>()
            func addLink(_ url: URL) {
                if seen.insert(url.absoluteString).inserted,
                   queue.filter({ $0.type != "file" }).count < Self.maxLinks {
                    queue.append(SharedItem(type: "url", value: url.absoluteString))
                }
            }
            var fileCount = 0
            for index in providers.indices {
                if let name = fileResults[index], fileCount < Self.maxFiles {
                    queue.append(SharedItem(type: "file", value: name))
                    fileCount += 1
                }
                for url in urlResults[index] ?? [] { addLink(url) }
                if let text = textResults[index] {
                    let found = Self.extractURLs(from: text)
                    if found.isEmpty {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            queue.append(SharedItem(type: "text", value: String(trimmed.prefix(500))))
                        }
                    } else {
                        for url in found { addLink(url) }
                    }
                }
            }
            guard !queue.isEmpty else {
                self.detailLabel.text = "没有可接收的 IPA 或链接"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.finish() }
                return
            }
            self.enqueue(queue)
            self.detailLabel.text = self.summaryText(queue: queue)
            self.openMainApp()
        }
    }

    /// Copies one shared file into the app-group inbox when it
    /// is an IPA; anything else is ignored (nil). The copy
    /// happens inside loadFileRepresentation's callback while
    /// the temporary URL is still valid.
    private func parkFile(at url: URL, suggestedName: String?) -> String? {
        let ext = url.pathExtension.lowercased()
        guard ext == "ipa" else { return nil }
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroup) else { return nil }
        let inbox = container.appendingPathComponent(Self.inboxFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let base = (suggestedName?.isEmpty == false ? suggestedName! : url.lastPathComponent)
        let safeBase = base.hasSuffix("." + ext) || base.lowercased().hasSuffix("." + ext)
            ? base : base + "." + ext
        let name = "\(UUID().uuidString)-\(safeBase)"
        let destination = inbox.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return name
        } catch {
            return nil
        }
    }

    /// Appends to the app-group queue (never overwrites: two
    /// shares in a row must both survive).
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
        guard let url = URL(string: "sourcebox://share-in") else {
            finish()
            return
        }
        extensionContext?.open(url) { [weak self] success in
            guard let self else { return }
            if success {
                self.finish()
            } else {
                self.detailLabel.text = "已保存，打开 SourceBox 即可处理"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.finish() }
            }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func summaryText(queue: [SharedItem]) -> String {
        let files = queue.filter { $0.type == "file" }.count
        let links = queue.count - files
        var parts: [String] = []
        if files > 0 { parts.append("\(files) 个安装包") }
        if links > 0 { parts.append("\(links) 个链接") }
        return parts.joined(separator: " · ") + "\n正在发送到 SourceBox…"
    }

    // MARK: Link extraction

    private static func extractURLs(from text: String) -> [URL] {
        var results: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL?) {
            guard let url, seen.insert(url.absoluteString).inserted else { return }
            results.append(url)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["http", "https", "itms-services", "itms", "sourcebox"].contains(scheme) {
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
