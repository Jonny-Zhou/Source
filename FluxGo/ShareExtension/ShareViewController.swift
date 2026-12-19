import UIKit
import UniformTypeIdentifiers

/// Receives a shared URL/text, parks it in the app group,
/// then opens FluxGo, which picks the pending link up on
/// foreground and starts the download.
final class ShareViewController: UIViewController {
    static let appGroup = "group.com.jonny.fluxgo"
    static let pendingURLKey = "fluxgo.pendingURL"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "正在发送到 FluxGo…"
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        handleShare()
    }

    private func handleShare() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish()
            return
        }
        let providers = items.flatMap { $0.attachments ?? [] }
        let group = DispatchGroup()
        var found: String?

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                    if let url = item as? URL { found = url.absoluteString }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
                    if found == nil, let text = item as? String,
                       let url = Self.extractURL(from: text) {
                        found = url.absoluteString
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            if let found {
                UserDefaults(suiteName: Self.appGroup)?.set(found, forKey: Self.pendingURLKey)
                self.openMainApp()
            }
            self.finish()
        }
    }

    private func openMainApp() {
        guard let url = URL(string: "fluxgo://add") else { return }
        extensionContext?.open(url) { _ in }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    private static func extractURL(from text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector?.firstMatch(in: text, range: range),
              let url = match.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}
