import Foundation

/// OTA 安装链接解析。
///
/// 机制借鉴 IpaDownloadTool 1.2（Jonny 提供的参考 IPA）：
/// IPA 分发站对 iOS 浏览器返回 itms-services:// 安装链接，
/// 拦截该链接、取出其中的 plist 清单地址，拉取清单后
/// 从 items.assets 里 kind == software-package 的条目
/// 拿到真实 IPA 直链，再交给下载引擎。
/// 清单请求带 App Store 守护进程的 User-Agent，
/// 与参考实现一致（部分分发站按 UA 放行清单）。
enum OTAResolver {

    /// 参考实现抓清单时用的 UA（appstored 格式，版本号已更新）。
    static let manifestUserAgent =
        "com.apple.appstored/1.0 iOS/26.0 model/iPhone17,1 hwp/t8140 build/23A341 (6; dt:158) AMS/1"

    struct ManifestInfo: Identifiable {
        var id: String { ipaURL.absoluteString }
        var title: String
        var bundleID: String?
        var version: String?
        var iconURL: URL?
        var ipaURL: URL
        var manifestURL: URL
    }

    enum ResolveError: LocalizedError {
        case noManifestURL
        case fetchFailed(String)
        case badManifest

        var errorDescription: String? {
            switch self {
            case .noManifestURL:
                return "没能从安装链接里找出清单（plist）地址。"
            case .fetchFailed(let detail):
                return "清单拉取失败：\(detail)"
            case .badManifest:
                return "清单里没有找到 IPA 下载地址。"
            }
        }
    }

    /// 从 itms-services:// 链接里提取清单地址。
    /// 参考实现的 getPlistPathUrlStr：先百分号解码，
    /// 优先找 itemService= 标记，其次 url= 标记，
    /// 取标记之后的部分作为清单地址。
    static func manifestURL(fromInstallURL url: URL) -> URL? {
        let raw = url.absoluteString
        // 标准形态：itms-services://?action=download-manifest&url=<plist>
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let value = components.queryItems?.first(where: { $0.name == "url" })?.value,
           let manifest = URL(string: value),
           let scheme = manifest.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return manifest
        }
        // 兜底：标记扫描（部分站点把清单地址拼在 itemService= 后面，
        // 或整体二次编码）。解码最多两轮。
        var decoded = raw
        for _ in 0..<2 {
            guard let next = decoded.removingPercentEncoding, next != decoded else { break }
            decoded = next
        }
        for marker in ["itemService=", "url="] {
            guard let range = decoded.range(of: marker, options: [.caseInsensitive]) else { continue }
            var tail = String(decoded[range.upperBound...])
            if let amp = tail.firstIndex(of: "&") {
                tail = String(tail[..<amp])
            }
            if let manifest = URL(string: tail),
               let scheme = manifest.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return manifest
            }
        }
        return nil
    }

    /// 拉取并解析 OTA 清单，返回应用信息与 IPA 直链。
    /// 两段尝试：先 appstored UA（参考实现的做法，部分站按 UA 放行）；
    /// 失败再用浏览器 UA + 页面 Cookie 重试（部分站的清单按登录态/会话放行，
    /// 如商店类分发页先走 UDID/令牌流程再给清单）。
    static func resolve(manifestURL: URL, referer: URL?,
                        cookieHeader: String? = nil,
                        browserUserAgent: String? = nil) async throws -> ManifestInfo {
        var lastError: ResolveError = .badManifest
        let attempts: [(ua: String, cookie: String?)] = [
            (manifestUserAgent, cookieHeader),
            (browserUserAgent ?? manifestUserAgent, cookieHeader)
        ]
        for (index, attempt) in attempts.enumerated() {
            if index == 1, browserUserAgent == nil { break }
            do {
                let data = try await fetchManifest(manifestURL: manifestURL,
                                                   userAgent: attempt.ua,
                                                   cookieHeader: attempt.cookie,
                                                   referer: referer)
                if let info = parseManifest(data: data, manifestURL: manifestURL) {
                    return info
                }
                lastError = .badManifest
            } catch let error as ResolveError {
                lastError = error
            } catch {
                lastError = .fetchFailed(error.localizedDescription)
            }
        }
        throw lastError
    }

    private static func fetchManifest(manifestURL: URL, userAgent: String,
                                      cookieHeader: String?, referer: URL?) async throws -> Data {
        var request = URLRequest(url: manifestURL)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let cookieHeader, !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }
        request.timeoutInterval = 30

        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (body, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ResolveError.fetchFailed("HTTP \(http.statusCode)")
            }
            return body
        } catch let error as ResolveError {
            throw error
        } catch {
            throw ResolveError.fetchFailed(error.localizedDescription)
        }
    }

    /// 解析清单 plist：items[0].assets 中
    /// kind == software-package 的 url 是 IPA 直链；
    /// display-image / full-size-image 是图标；
    /// metadata 给标题、包名、版本。
    static func parseManifest(data: Data, manifestURL: URL) -> ManifestInfo? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = plist as? [String: Any],
              let items = root["items"] as? [[String: Any]],
              let item = items.first,
              let assets = item["assets"] as? [[String: Any]] else {
            return nil
        }
        var ipaURL: URL?
        var iconURL: URL?
        for asset in assets {
            guard let kind = asset["kind"] as? String,
                  let urlString = asset["url"] as? String,
                  let assetURL = URL(string: urlString) else { continue }
            switch kind {
            case "software-package":
                ipaURL = assetURL
            case "display-image", "full-size-image":
                if iconURL == nil || kind == "full-size-image" {
                    iconURL = assetURL
                }
            default:
                break
            }
        }
        guard let ipaURL else { return nil }
        let metadata = item["metadata"] as? [String: Any] ?? [:]
        let title = (metadata["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = ipaURL.deletingPathExtension().lastPathComponent
        return ManifestInfo(
            title: (title?.isEmpty == false ? title! : fallback),
            bundleID: metadata["bundle-identifier"] as? String,
            version: metadata["bundle-version"] as? String,
            iconURL: iconURL,
            ipaURL: ipaURL,
            manifestURL: manifestURL
        )
    }

    /// 清单标题 → 安全的 IPA 文件名。
    static func ipaFileName(for info: ManifestInfo) -> String {
        var name = info.title
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        name = name.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = info.ipaURL.deletingPathExtension().lastPathComponent
        }
        return name + ".ipa"
    }
}
