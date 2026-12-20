import Foundation
import WebKit
import CryptoKit

// MARK: - Douyin no-watermark resolver
//
// Ported from Evil0ctal/Douyin_TikTok_Download_API (Apache-2.0):
//   src/dtk/signing/native/{sm3,abogus,websign,tokens}.py
//   src/dtk/platforms/douyin/{params,parser}.py
// The a_bogus + x-secsdk-web-signature signing is pure computation;
// the visitor cookies (UIFID_TEMP / ttwid / s_v_web_id) are issued
// by Douyin to a browser that loaded its page, so FluxGo mints them
// with a hidden WKWebView using the same desktop fingerprint the
// signed request carries.

enum DouyinError: LocalizedError {
    case notDouyin
    case badLink
    case mintFailed
    case http(Int, String)
    case api(String)
    case noMedia

    var errorDescription: String? {
        switch self {
        case .notDouyin: return "不是抖音链接"
        case .badLink: return "链接里没找到作品 ID"
        case .mintFailed: return "抖音访客身份获取失败，稍后再试"
        case .http(let code, let body): return "抖音接口 HTTP \(code)：\(body.prefix(120))"
        case .api(let message): return "抖音解析失败：\(message)"
        case .noMedia: return "没找到可下载的视频或图片"
        }
    }
}

struct DouyinMedia {
    var title: String
    var author: String
    var isAlbum: Bool
    /// Video: one URL. Album: every original image URL.
    var urls: [URL]
    var qualityLabel: String
    var headers: [String: String]
}

enum DouyinLink {
    static func isDouyin(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let rule = ParserRulesStore.shared.rule(for: "douyin")
        if let hosts = rule?.hosts, hosts.map({ $0.lowercased() }).contains(host) { return true }
        if let suffixes = rule?.hostSuffixes, suffixes.contains(where: { host.hasSuffix($0.lowercased()) }) { return true }
        return host == "v.douyin.com" || host.hasSuffix(".douyin.com") || host == "douyin.com"
            || host.hasSuffix(".iesdouyin.com") || host == "iesdouyin.com"
    }

    static func awemeID(from url: URL) -> String? {
        let rule = ParserRulesStore.shared.rule(for: "douyin")
        let pathMarkers = rule?.idPathMarkers ?? ["video", "note"]
        let parts = url.pathComponents
        for (index, part) in parts.enumerated() where pathMarkers.contains(part) {
            if index + 1 < parts.count {
                let candidate = parts[index + 1]
                if candidate.allSatisfy(\.isNumber), candidate.count >= 10 { return candidate }
            }
        }
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for name in rule?.idQueryNames ?? ["modal_id", "aweme_id", "item_id"] {
                if let value = items.first(where: { $0.name == name })?.value,
                   value.allSatisfy(\.isNumber), value.count >= 10 { return value }
            }
        }
        return nil
    }

    /// Author homepage: /user/{sec_uid} (share links
    /// land here after expansion), or a sec_uid
    /// query on a share/user path.
    static func isAuthorURL(_ url: URL) -> Bool {
        secUID(from: url) != nil
    }

    static func secUID(from url: URL) -> String? {
        let parts = url.pathComponents
        for (index, part) in parts.enumerated() where part == "user" {
            if index + 1 < parts.count {
                let candidate = parts[index + 1]
                if candidate.count >= 10 { return candidate }
            }
        }
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for name in ["sec_uid", "sec_user_id"] {
                if let value = items.first(where: { $0.name == name })?.value, value.count >= 10 {
                    return value
                }
            }
        }
        return nil
    }
}

// MARK: - SM3 (GB/T 32905-2016), ported from dtk/signing/native/sm3.py

enum SM3 {
    private static let iv: [UInt32] = [
        0x7380166F, 0x4914B2B9, 0x172442D7, 0xDA8A0600,
        0xA96F30BC, 0x163138AA, 0xE38DEE4D, 0xB0FB0E4E,
    ]

    private static func rotl(_ v: UInt32, _ bits: Int) -> UInt32 {
        let b = UInt32(bits % 32)
        return (v << b) | (v >> (32 - b))
    }

    private static func ff(_ j: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        j < 16 ? x ^ y ^ z : (x & y) | (x & z) | (y & z)
    }

    private static func gg(_ j: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        j < 16 ? x ^ y ^ z : (x & y) | (~x & z)
    }

    private static func expand(_ block: [UInt8]) -> ([UInt32], [UInt32]) {
        var w = [UInt32](repeating: 0, count: 68)
        for i in 0..<16 {
            w[i] = UInt32(block[i * 4]) << 24 | UInt32(block[i * 4 + 1]) << 16
                | UInt32(block[i * 4 + 2]) << 8 | UInt32(block[i * 4 + 3])
        }
        for j in 16..<68 {
            let w3 = w[j - 3]
            let w13 = w[j - 13]
            let x = w[j - 16] ^ w[j - 9] ^ rotl(w3, 15)
            let p1 = x ^ rotl(x, 15) ^ rotl(x, 23)
            w[j] = p1 ^ rotl(w13, 7) ^ w[j - 6]
        }
        let w1 = (0..<64).map { w[$0] ^ w[$0 + 4] }
        return (w, w1)
    }

    private static func compress(_ state: [UInt32], _ block: [UInt8]) -> [UInt32] {
        let (w, w1) = expand(block)
        var (a, b, c, d, e, f, g, h) = (state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7])
        for j in 0..<64 {
            let t: UInt32 = j < 16 ? 0x79CC4519 : 0x7A879D8A
            let ss1 = rotl(rotl(a, 12) &+ e &+ rotl(t, j), 7)
            let ss2 = ss1 ^ rotl(a, 12)
            let tt1 = ff(j, a, b, c) &+ d &+ ss2 &+ w1[j]
            let tt2 = gg(j, e, f, g) &+ h &+ ss1 &+ w[j]
            d = c
            c = rotl(b, 9)
            b = a
            a = tt1
            h = g
            g = rotl(f, 19)
            f = e
            e = tt2 ^ rotl(tt2, 9) ^ rotl(tt2, 17)
        }
        let out = [a, b, c, d, e, f, g, h]
        return zip(state, out).map { $0 ^ $1 }
    }

    static func hash(_ message: [UInt8]) -> [UInt8] {
        var state = iv
        var padded = message
        let bitLength = UInt64(message.count) * 8
        padded.append(0x80)
        while padded.count % 64 != 56 { padded.append(0) }
        for i in (0..<8).reversed() { padded.append(UInt8((bitLength >> (8 * i)) & 0xFF)) }
        for offset in stride(from: 0, to: padded.count, by: 64) {
            state = compress(state, Array(padded[offset..<(offset + 64)]))
        }
        var digest: [UInt8] = []
        for word in state {
            digest.append(UInt8(word >> 24)); digest.append(UInt8((word >> 16) & 0xFF))
            digest.append(UInt8((word >> 8) & 0xFF)); digest.append(UInt8(word & 0xFF))
        }
        return digest
    }

    static func hash(_ text: String) -> [UInt8] { hash(Array(text.utf8)) }
}

// MARK: - A-Bogus, ported from dtk/signing/native/abogus.py

enum ABogus {
    static var userAgent: String {
        ParserRulesStore.shared.userAgent("douyin", fallback: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36")
    }
    static var browserInfo: String {
        ParserRulesStore.shared.param("douyin", "browserInfo", fallback: "1920|947|1920|1032|1920|1032|1920|1080|Win32")
    }

    private static let s3 = Array("ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe")
    private static let s4 = Array("Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe")
    private static var salt: String { ParserRulesStore.shared.param("douyin", "abogusSalt", fallback: "dhzx") }
    private static let headerMagic: (UInt8, UInt8) = (3, 82)
    private static let sdkVersion: [UInt8] = [1, 0, 1, 0]
    private static let payloadKey: UInt8 = 0xD3
    private static let fortnightEpochMs: Int64 = 1_721_836_800_000
    private static var pageID: Int { Int(ParserRulesStore.shared.param("douyin", "abogusPageId", fallback: "6241")) ?? 6241 }
    private static var aid: Int { Int(ParserRulesStore.shared.param("douyin", "abogusAid", fallback: "6383")) ?? 6383 }
    private static let noiseMasks: [UInt8] = [0x91, 0x42, 0x2C]
    private static let dataMasks: [UInt8] = [0x6E, 0xBD, 0xD3]
    private static let fieldOrder: [String] = [
        "L34", "L44", "L56", "L61", "L73", "L29", "L70", "L45", "L35", "L49",
        "L38", "L66", "L51", "L68", "L28", "L48", "L64", "L47", "L30", "L71",
        "L26", "L55", "L31", "L69", "L59", "L40", "L62", "L63", "L27", "L72",
        "L41", "L74", "L57", "L52", "L42", "L39", "L33", "L67", "L53", "L43",
        "L65", "L46", "L36", "L24", "L60", "L32", "L79", "L80", "L84", "L85",
    ]
    private static let envFlags = 1
    private static let detectFlags = 14

    private static func rand() -> Double { Double.random(in: 0..<1) }

    /// The SDK's RC4 variant: descending S-box, multiplying key schedule.
    private static func rc4(key: [UInt8], data: [UInt8]) -> [UInt8] {
        var box = [Int](repeating: 0, count: 256)
        for i in 0..<256 { box[255 - i] = i }
        var j = 0
        for i in 0..<256 {
            j = (j * box[i] + j + Int(key[i % key.count])) % 256
            box.swapAt(i, j)
        }
        var out = [UInt8](repeating: 0, count: data.count)
        var i = 0
        j = 0
        for (index, byte) in data.enumerated() {
            i = (i + 1) % 256
            j = (j + box[i]) % 256
            box.swapAt(i, j)
            out[index] = byte ^ UInt8(box[(box[i] + box[j]) % 256])
        }
        return out
    }

    private static func encodeBase64(_ data: [UInt8], alphabet: [Character]) -> String {
        var out: [Character] = []
        for offset in stride(from: 0, to: data.count, by: 3) {
            let chunk = Array(data[offset..<min(offset + 3, data.count)])
            var block: UInt32 = 0
            for k in 0..<3 { block = (block << 8) | UInt32(k < chunk.count ? chunk[k] : 0) }
            let digits = [(block >> 18) & 0x3F, (block >> 12) & 0x3F, (block >> 6) & 0x3F, block & 0x3F]
            for d in digits.prefix(chunk.count + 1) { out.append(alphabet[Int(d)]) }
        }
        let pad = (4 - out.count % 4) % 4
        return String(out) + String(repeating: "=", count: pad)
    }

    /// JS string → SDK bytes: one byte per UTF-16 unit below U+0100,
    /// two big-endian bytes above it.
    private static func jsBytes(_ text: String) -> [UInt8] {
        var out: [UInt8] = []
        for unit in text.utf16 {
            if unit & 0xFF00 != 0 { out.append(UInt8(unit >> 8)) }
            out.append(UInt8(unit & 0xFF))
        }
        return out
    }

    private static func leBytes(_ value: Int64, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8((value >> (8 * $0)) & 0xFF) }
    }

    private static func canary(_ digest: [UInt8], offset: Int, sentinel: UInt8, fallback: UInt8) -> UInt8 {
        for byte in digest[offset...] where byte != sentinel { return byte }
        return fallback
    }

    private static func digestOf(_ text: String) -> [UInt8] {
        SM3.hash(SM3.hash(text + salt))
    }

    private static func userAgentDigest(_ ua: String) -> [UInt8] {
        let key: [UInt8] = [UInt8(envFlags / 256), UInt8(envFlags % 256), UInt8(detectFlags % 256)]
        let trimmed = ua.trimmingCharacters(in: .whitespaces)
        let sealed = rc4(key: key, data: jsBytes(trimmed).map { $0 & 0xFF })
        return SM3.hash(encodeBase64(sealed, alphabet: s3))
    }

    private static func headerNoise() -> UInt8 {
        // Chrome family band base 0.
        UInt8((Int(rand() * 40)) & 0xFF)
    }

    private static func probeNoise() -> UInt8 {
        let value = Int(rand() * 240)
        return UInt8(value > 109 ? value + value % 2 + 1 : value)
    }

    private static func tripwireNoise() -> UInt8 {
        UInt8((Int(rand() * 255) & 0x4D) | 0xB2)
    }

    private static func maskPair(_ pair: (UInt8, UInt8), low: UInt8? = nil, high: UInt8? = nil) -> [UInt8] {
        let noise = Int(rand() * 65535)
        let lo = low ?? UInt8(noise & 0xFF)
        let hi = high ?? UInt8((noise >> 8) & 0xFF)
        return [
            (lo & 0xAA) | (pair.0 & 0x55),
            (lo & 0x55) | (pair.0 & 0xAA),
            (hi & 0xAA) | (pair.1 & 0x55),
            (hi & 0x55) | (pair.1 & 0xAA),
        ]
    }

    private static func expandNoise(_ body: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        for offset in stride(from: 0, to: body.count, by: 3) {
            let group = Array(body[offset..<min(offset + 3, body.count)])
            if group.count < 3 {
                out.append(group[0])
                if group.count > 1 && group[1] != 0 { out.append(group[1]) }
                continue
            }
            let noise = UInt8(Int(rand() * 1000) & 0xFF)
            for k in 0..<3 { out.append((noise & noiseMasks[k]) | (group[k] & dataMasks[k])) }
            out.append((group[0] & noiseMasks[0]) | (group[1] & noiseMasks[1]) | (group[2] & noiseMasks[2]))
        }
        return out
    }

    static func value(query: String, body: String = "") -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let digests: [String: [UInt8]] = [
            "query": digestOf(query),
            "body": digestOf(body),
            "user_agent": userAgentDigest(userAgent),
        ]
        let ink = nowMs - 1
        let fortnights = (nowMs - fortnightEpochMs) / (1000 * 60 * 60 * 24 * 14)
        let infoBytes = jsBytes(browserInfo)
        let tailBytes = jsBytes("\((nowMs + 3) & 0xFF),")

        var fields: [String: UInt8] = [
            "L24": 41,
            "L26": UInt8(fortnights & 0xFF),
            "L27": 6,
            "L28": 3,
            "L35": UInt8(envFlags & 0xFF),
            "L36": UInt8((envFlags / 256) & 0xFF),
            "L38": 0x21,
            "L39": 0,
            "L66": 3,
            "L79": UInt8(infoBytes.count & 0xFF),
            "L80": UInt8((infoBytes.count >> 8) & 0xFF),
            "L84": UInt8(tailBytes.count & 0xFF),
            "L85": UInt8((tailBytes.count >> 8) & 0xFF),
        ]
        for (index, byte) in leBytes(nowMs, 6).enumerated() { fields["L\(29 + index)"] = byte }
        for (index, byte) in leBytes(Int64(detectFlags), 4).enumerated() { fields["L\(44 + index)"] = byte }
        for index in 0..<4 { fields["L\(40 + index)"] = 0 }
        for (index, byte) in leBytes(ink, 6).enumerated() { fields["L\(60 + index)"] = byte }
        for (index, byte) in leBytes(Int64(pageID), 4).enumerated() { fields["L\(67 + index)"] = byte }
        for (index, byte) in leBytes(Int64(aid), 4).enumerated() { fields["L\(71 + index)"] = byte }

        // Digest chains: (slots, indices, canary(offset, sentinel, fallback))
        let chains: [(String, [String], [Int], (Int, UInt8, UInt8))] = [
            ("query", ["L48", "L49", "L51"], [9, 18], (3, 11, 12)),
            ("body", ["L52", "L53", "L55"], [10, 19], (4, 8, 9)),
            ("user_agent", ["L56", "L57", "L59"], [11, 21], (5, 12, 13)),
        ]
        for (name, slots, indices, can) in chains {
            let digest = digests[name]!
            let written: [UInt8] = [
                digest[indices[0]], digest[indices[1]],
                canary(digest, offset: can.0, sentinel: can.1, fallback: can.2),
            ]
            for (slot, value) in zip(slots, written) { fields[slot] = value }
        }

        let version = maskPair((sdkVersion[0], sdkVersion[1]))
            + maskPair((sdkVersion[2], sdkVersion[3]), low: probeNoise(), high: tripwireNoise())

        var checksum: UInt8 = 0
        for byte in version { checksum ^= byte }
        for name in fieldOrder { checksum ^= fields[name] ?? 0 }

        var bodyBytes = fieldOrder.map { fields[$0] ?? 0 }
        bodyBytes += infoBytes
        bodyBytes += tailBytes
        bodyBytes.append(checksum)

        let header = maskPair(headerMagic, high: headerNoise())
        let frame = expandNoise(bodyBytes)
        let sealed = rc4(key: [payloadKey], data: version + frame)
        return encodeBase64(header + sealed, alphabet: s4)
    }
}

// MARK: - x-secsdk-web-signature, ported from dtk/signing/native/websign.py

enum WebSign {
    static var salt: String { ParserRulesStore.shared.param("douyin", "websignSalt", fallback: "A96D855A08C0A9707F8BEF0D9A527E4E") }
    static let uifidCookieNames = ["uifid", "uifid_temp", "uifidtemp", "UIFID", "UIFID_TEMP", "UIFIDTEMP"]

    /// URLSearchParams serialization: quote with safe `*-._`.
    static func encodePairs(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(quote($0.0))=\(quote($0.1))" }.joined(separator: "&")
    }

    static func quote(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "*-._")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func sign(pairs: [(String, String)], uifid: String) -> (query: String, signature: String, headers: [String: String]) {
        let stamp = String(Int(Date().timeIntervalSince1970))
        var covered = pairs
        if !covered.contains(where: { $0.0 == "uifid" }) { covered.append(("uifid", uifid)) }
        covered.append(("timestamp", stamp))
        let query = encodePairs(covered)
        let digest = Insecure.MD5.hash(data: Data("\(uifid)_\(stamp)_\(salt)_\(query)".utf8))
        let signature = digest.map { String(format: "%02x", $0) }.joined()
        let headers = [
            "uifid": uifid,
            "x-secsdk-web-signature": signature,
            "x-secsdk-web-expire": stamp,
        ]
        return ("\(query)&x-secsdk-web-signature=\(signature)", signature, headers)
    }
}

// MARK: - Tokens, ported from dtk/signing/native/tokens.py

enum DouyinTokens {
    static func fakeMsToken() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-")
        var token = ""
        for _ in 0..<126 { token.append(alphabet[Int.random(in: 0..<alphabet.count)]) }
        return token + "=="
    }

    static func verifyFp() -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        let separators: Set<Int> = [8, 13, 18, 23]
        var tail = [Character](repeating: "0", count: 36)
        for index in 0..<36 {
            if separators.contains(index) { tail[index] = "_"; continue }
            if index == 14 { tail[index] = "4"; continue }
            var position = Int.random(in: 0..<alphabet.count)
            if index == 19 { position = (3 & position) | 8 }
            tail[index] = alphabet[position]
        }
        let ms = Int64(Date().timeIntervalSince1970 * 1000)
        return "verify_" + String(ms, radix: 36) + "_" + String(tail)
    }
}

// MARK: - Cookie minting via hidden WKWebView

@MainActor
final class DouyinCookieMinter: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var pollTask: Task<Void, Never>?

    func mint() async throws -> [String: String] {
        if let cached = DouyinResolver.cachedCookies() { return cached }
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
            wv.customUserAgent = ABogus.userAgent
            wv.navigationDelegate = self
            webView = wv
            wv.load(URLRequest(url: ParserRulesStore.shared.endpointURL("douyin", "home", fallback: "https://www.douyin.com/")))
            pollTask = Task { [weak self] in
                // Poll the cookie store until the visitor cookies land.
                for _ in 0..<40 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard let self, self.continuation != nil else { return }
                    let cookies = await self.harvest()
                    if WebSign.uifidCookieNames.contains(where: { cookies[$0] != nil }),
                       cookies["ttwid"] != nil {
                        self.finish(.success(cookies))
                        return
                    }
                }
                self?.finish(.failure(DouyinError.mintFailed))
            }
        }
    }

    private func harvest() async -> [String: String] {
        guard let store = webView?.configuration.websiteDataStore.httpCookieStore else { return [:] }
        let cookies = await store.allCookies()
        var jar: [String: String] = [:]
        for cookie in cookies where cookie.domain.contains("douyin") {
            jar[cookie.name] = cookie.value
        }
        return jar
    }

    private func finish(_ result: Result<[String: String], Error>) {
        pollTask?.cancel()
        pollTask = nil
        webView?.stopLoading()
        webView = nil
        let cont = continuation
        continuation = nil
        switch result {
        case .success(let jar):
            DouyinResolver.storeCookies(jar)
            cont?.resume(returning: jar)
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }
}

// MARK: - Page-render fallback
//
// Loads the video page in a hidden WKWebView and extracts the
// aweme detail JSON embedded in the page (_ROUTER_DATA /
// RENDER_DATA), then feeds it to the same parser as the API route.

@MainActor
final class DouyinPageExtractor: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<DouyinMedia, Error>?
    private var pollTask: Task<Void, Never>?

    func extract(awemeID: String) async throws -> DouyinMedia {
        try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let config = WKWebViewConfiguration()
            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
            wv.customUserAgent = ABogus.userAgent
            wv.navigationDelegate = self
            webView = wv
            wv.load(URLRequest(url: ParserRulesStore.shared.endpointURL("douyin", "videoPage", fallback: "https://www.douyin.com/video/{awemeId}", replacing: ["awemeId": awemeID])))
            pollTask = Task { [weak self] in
                for _ in 0..<30 {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard let self, self.continuation != nil else { return }
                    if let media = try? await self.probe() {
                        self.finish(.success(media))
                        return
                    }
                }
                self?.finish(.failure(DouyinError.api("页面解析超时")))
            }
        }
    }

    private func probe() async throws -> DouyinMedia {
        guard let wv = webView else { throw DouyinError.api("webview gone") }
        let script = """
        (() => {
          const pick = (obj, depth) => {
            if (!obj || typeof obj !== 'object' || depth > 6) return null;
            if (obj.aweme_detail && obj.aweme_detail.video) return obj.aweme_detail;
            if (obj.video && obj.video.play_addr && obj.desc !== undefined) return obj;
            for (const k of Object.keys(obj)) { const r = pick(obj[k], depth + 1); if (r) return r; }
            return null;
          };
          let data = null;
          try { data = window._ROUTER_DATA; } catch (e) {}
          if (!data) { try { data = JSON.parse(document.getElementById('RENDER_DATA').textContent); } catch (e) {} }
          if (!data) { try { data = JSON.parse(decodeURIComponent(document.getElementById('RENDER_DATA').textContent)); } catch (e) {} }
          const detail = pick(data, 0);
          return detail ? JSON.stringify(detail) : null;
        })()
        """
        let result = try await wv.evaluateJavaScript(script)
        guard let json = result as? String, let data = json.data(using: .utf8) else {
            throw DouyinError.api("页面数据未就绪")
        }
        return try DouyinResolver.parseDetailObject(data)
    }

    private func finish(_ result: Result<DouyinMedia, Error>) {
        pollTask?.cancel()
        pollTask = nil
        webView?.stopLoading()
        webView = nil
        let cont = continuation
        continuation = nil
        switch result {
        case .success(let media): cont?.resume(returning: media)
        case .failure(let error): cont?.resume(throwing: error)
        }
    }
}

// MARK: - Resolver

enum DouyinResolver {
    private static let cookieKey = "fluxgo.douyinCookies"
    private static let cookieDateKey = "fluxgo.douyinCookiesDate"

    static func cachedCookies() -> [String: String]? {
        let defaults = UserDefaults.standard
        guard let date = defaults.object(forKey: cookieDateKey) as? Date,
              Date().timeIntervalSince(date) < 6 * 3600,
              let jar = defaults.dictionary(forKey: cookieKey) as? [String: String],
              WebSign.uifidCookieNames.contains(where: { jar[$0] != nil }) else { return nil }
        return jar
    }

    static func storeCookies(_ jar: [String: String]) {
        UserDefaults.standard.set(jar, forKey: cookieKey)
        UserDefaults.standard.set(Date(), forKey: cookieDateKey)
    }

    static func clearCookies() {
        UserDefaults.standard.removeObject(forKey: cookieKey)
        UserDefaults.standard.removeObject(forKey: cookieDateKey)
    }

    @MainActor
    static func resolve(_ url: URL) async throws -> DouyinMedia {
        await ParserRulesStore.shared.refreshIfNeeded()
        guard DouyinLink.isDouyin(url) else { throw DouyinError.notDouyin }
        guard ParserRulesStore.shared.isEnabled("douyin") else {
            throw DouyinError.api("抖音解析已暂停（规则 v\(ParserRulesStore.shared.version)）")
        }
        let awemeID = try await resolveAwemeID(url)
        do {
            return try await fetchDetail(awemeID: awemeID, remint: false)
        } catch {
            // Stale visitor identity is the common failure: mint once more.
            clearCookies()
            do {
                return try await fetchDetail(awemeID: awemeID, remint: true)
            } catch {
                // Last resort: render the video page in a web view
                // and lift the detail JSON the page itself loaded.
                FluxLog.write("douyin api route failed, page fallback: \(error.localizedDescription)")
                return try await DouyinPageExtractor().extract(awemeID: awemeID)
            }
        }
    }

    // MARK: Author batch

    /// Signed GET shared by the author endpoints:
    /// fetchDetail's signing block with business
    /// parameters swapped in (same fingerprint set +
    /// msToken + a_bogus + WebSign — the combination
    /// the detail route already runs on device).
    @MainActor
    private static func signedData(path: String, business: [(String, String)]) async throws -> Data {
        let jar = try await DouyinCookieMinter().mint()
        guard let uifid = WebSign.uifidCookieNames.compactMap({ jar[$0] }).first else {
            throw DouyinError.mintFailed
        }
        let store = ParserRulesStore.shared
        func p(_ key: String, _ fallback: String) -> String { store.param("douyin", key, fallback: fallback) }
        var pairs: [(String, String)] = [
            ("device_platform", p("device_platform", "webapp")), ("aid", p("aid", "6383")), ("channel", p("channel", "channel_pc_web")),
            ("pc_client_type", p("pc_client_type", "1")), ("version_code", p("version_code", "290100")), ("version_name", p("version_name", "29.1.0")),
            ("cookie_enabled", p("cookie_enabled", "true")), ("screen_width", p("screen_width", "1920")), ("screen_height", p("screen_height", "1080")),
            ("browser_language", p("browser_language", "zh-CN")), ("browser_platform", p("browser_platform", "Win32")), ("browser_name", p("browser_name", "Chrome")),
            ("browser_version", p("browser_version", "130.0.0.0")), ("browser_online", p("browser_online", "true")), ("engine_name", p("engine_name", "Blink")),
            ("engine_version", p("engine_version", "130.0.0.0")), ("os_name", p("os_name", "Windows")), ("os_version", p("os_version", "10")),
            ("cpu_core_num", p("cpu_core_num", "12")), ("device_memory", p("device_memory", "8")), ("platform", p("platform", "PC")),
            ("downlink", p("downlink", "10")), ("effective_type", p("effective_type", "4g")), ("round_trip_time", p("round_trip_time", "0")),
            ("update_version_code", p("update_version_code", "170400")),
        ]
        pairs += business
        pairs.append(("msToken", jar["msToken"] ?? DouyinTokens.fakeMsToken()))
        let signedQuery = pairs.map { "\(formQuote($0.0))=\(formQuote($0.1))" }.joined(separator: "&")
        var covered = pairs + [("a_bogus", ABogus.value(query: signedQuery))]
        let verifyFp = jar["s_v_web_id"] ?? DouyinTokens.verifyFp()
        covered.append(("verifyFp", verifyFp))
        covered.append(("fp", verifyFp))
        let (query, _, signHeaders) = WebSign.sign(pairs: covered, uifid: uifid)
        guard let requestURL = URL(string: "https://www.douyin.com\(path)?\(query)") else { throw DouyinError.badLink }
        var request = URLRequest(url: requestURL)
        request.setValue(ABogus.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(store.headers("douyin")["Referer"] ?? "https://www.douyin.com/", forHTTPHeaderField: "Referer")
        request.setValue(jar.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        for (key, value) in signHeaders { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw DouyinError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// Author homepage batch: every public work as
    /// a multi-item selection (videos direct, albums
    /// per image). Pages /aweme/post/ by max_cursor
    /// up to 300 works; a mid-list risk-control stop
    /// returns what was gathered, marked partial.
    @MainActor
    static func authorMedia(_ url: URL) async throws -> ResolvedMedia {
        guard let secUID = DouyinLink.secUID(from: url) else {
            throw DouyinError.api("没识别到作者主页，请粘贴作者主页链接（douyin.com/user/…）")
        }
        do {
            return try await fetchAuthorWorks(secUID: secUID)
        } catch {
            clearCookies()
            return try await fetchAuthorWorks(secUID: secUID)
        }
    }

    @MainActor
    private static func fetchAuthorWorks(secUID: String, cap: Int = 300) async throws -> ResolvedMedia {
        var works: [(id: String, media: DouyinMedia, cover: URL?, created: Int64)] = []
        var seen = Set<String>()
        var cursor = "0"
        var author = ""
        var partial = false
        pageLoop: while works.count < cap {
            let data = try await signedData(path: "/aweme/v1/web/aweme/post/", business: [
                ("sec_user_id", secUID), ("max_cursor", cursor), ("count", "20"),
                ("publish_video_strategy_type", "2"), ("from_user_page", "1"),
                ("locate_query", "false"), ("need_time_list", "1"),
                ("show_live_replay_strategy", "1"), ("time_list_query", "0"),
                ("pc_libra_divert", "Windows"), ("whale_cut_token", ""),
            ])
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DouyinError.api("响应不是 JSON")
            }
            if let code = (root["status_code"] as? NSNumber)?.intValue, code != 0 {
                if works.isEmpty { throw DouyinError.api((root["status_msg"] as? String) ?? "status_code=\(code)") }
                partial = true
                break pageLoop
            }
            let list = root["aweme_list"] as? [[String: Any]] ?? []
            if list.isEmpty { break }
            for detail in list {
                guard let id = detail["aweme_id"] as? String, seen.insert(id).inserted else { continue }
                guard let media = try? parseDetailDict(detail) else { continue }
                if author.isEmpty {
                    author = ((detail["author"] as? [String: Any])?["nickname"] as? String) ?? ""
                }
                let video = detail["video"] as? [String: Any]
                let coverStr = ((video?["origin_cover"] as? [String: Any])?["url_list"] as? [String])?.first
                    ?? ((video?["cover"] as? [String: Any])?["url_list"] as? [String])?.first
                    ?? ((detail["images"] as? [[String: Any]])?.first?["url_list"] as? [String])?.first
                let created = (detail["create_time"] as? NSNumber)?.int64Value ?? 0
                works.append((id, media, coverStr.flatMap(URL.init(string:)), created))
                if works.count >= cap { break }
            }
            let hasMore = (root["has_more"] as? NSNumber)?.intValue ?? 0
            let next = (root["max_cursor"] as? NSNumber).map { String($0.int64Value) } ?? cursor
            if hasMore == 0 || next == cursor { break }
            cursor = next
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        if works.isEmpty {
            let profile = try? await signedData(path: "/aweme/v1/web/user/profile/other/", business: [
                ("sec_user_id", secUID), ("publish_video_strategy_type", "2"), ("personal_center_strategy", "1"),
            ])
            let user = profile.flatMap { try? JSONSerialization.jsonObject(with: $0) }
                .flatMap { ($0 as? [String: Any])?["user"] as? [String: Any] }
            if let user, ((user["aweme_count"] as? NSNumber)?.intValue ?? 0) == 0 {
                throw DouyinError.api("该作者暂无公开作品")
            }
            throw DouyinError.api(user == nil ? "作者不存在或主页已设为私密" : "该作者暂无可下载的公开作品")
        }
        var options: [MediaOption] = []
        for work in works {
            let title = work.media.title.isEmpty ? "抖音作品" : work.media.title
            let stem = MediaResolver.workStem(title, fallback: "抖音作品")
            let day = MediaResolver.dateLabel(work.created)
            if work.media.isAlbum {
                for (i, u) in work.media.urls.enumerated() {
                    var option = MediaOption(label: "\(title) · 图集 \(i + 1)/\(work.media.urls.count)", kind: .image,
                                             url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil,
                                             previewURL: work.cover ?? u, source: day)
                    option.fileStem = "\(stem)-\(i + 1)"
                    options.append(option)
                }
            } else if let u = work.media.urls.first {
                var option = MediaOption(label: "\(title) · \(work.media.qualityLabel)", kind: .video,
                                         url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil,
                                         previewURL: work.cover, source: day)
                option.fileStem = stem
                options.append(option)
            }
        }
        let name = author.isEmpty ? "抖音作者" : author
        let title = partial
            ? "\(name) 的作品（已加载 \(works.count) 条，后续被风控拦截）"
            : "\(name) 的作品（\(works.count)）"
        return ResolvedMedia(platform: .douyin, title: title, author: name,
                             options: options,
                             headers: works.first?.media.headers ?? ["User-Agent": ABogus.userAgent, "Referer": "https://www.douyin.com/"],
                             multiItem: true)
    }

    private static func resolveAwemeID(_ url: URL) async throws -> String {
        if let id = DouyinLink.awemeID(from: url) { return id }
        var request = URLRequest(url: url)
        request.setValue(ABogus.userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        if let final = response.url, let id = DouyinLink.awemeID(from: final) { return id }
        throw DouyinError.badLink
    }

    @MainActor
    private static func fetchDetail(awemeID: String, remint: Bool) async throws -> DouyinMedia {
        let jar = try await DouyinCookieMinter().mint()
        guard let uifid = WebSign.uifidCookieNames.compactMap({ jar[$0] }).first else {
            throw DouyinError.mintFailed
        }

        let store = ParserRulesStore.shared
        func p(_ key: String, _ fallback: String) -> String { store.param("douyin", key, fallback: fallback) }
        var pairs: [(String, String)] = [
            ("device_platform", p("device_platform", "webapp")), ("aid", p("aid", "6383")), ("channel", p("channel", "channel_pc_web")),
            ("pc_client_type", p("pc_client_type", "1")), ("version_code", p("version_code", "290100")), ("version_name", p("version_name", "29.1.0")),
            ("cookie_enabled", p("cookie_enabled", "true")), ("screen_width", p("screen_width", "1920")), ("screen_height", p("screen_height", "1080")),
            ("browser_language", p("browser_language", "zh-CN")), ("browser_platform", p("browser_platform", "Win32")), ("browser_name", p("browser_name", "Chrome")),
            ("browser_version", p("browser_version", "130.0.0.0")), ("browser_online", p("browser_online", "true")), ("engine_name", p("engine_name", "Blink")),
            ("engine_version", p("engine_version", "130.0.0.0")), ("os_name", p("os_name", "Windows")), ("os_version", p("os_version", "10")),
            ("cpu_core_num", p("cpu_core_num", "12")), ("device_memory", p("device_memory", "8")), ("platform", p("platform", "PC")),
            ("downlink", p("downlink", "10")), ("effective_type", p("effective_type", "4g")), ("round_trip_time", p("round_trip_time", "0")),
            ("update_version_code", p("update_version_code", "170400")), ("aweme_id", awemeID),
        ]
        pairs.append(("msToken", jar["msToken"] ?? DouyinTokens.fakeMsToken()))

        // a_bogus signs the form-encoded query (urlencode / quote_plus).
        let signedQuery = pairs.map { "\(formQuote($0.0))=\(formQuote($0.1))" }.joined(separator: "&")
        let bogus = ABogus.value(query: signedQuery)
        var covered = pairs + [("a_bogus", bogus)]
        let verifyFp = jar["s_v_web_id"] ?? DouyinTokens.verifyFp()
        covered.append(("verifyFp", verifyFp))
        covered.append(("fp", verifyFp))
        let (query, _, signHeaders) = WebSign.sign(pairs: covered, uifid: uifid)

        let detailBase = store.endpoint("douyin", "detail", fallback: "https://www.douyin.com/aweme/v1/web/aweme/detail/")
        let endpoint = "\(detailBase)?\(query)"
        guard let requestURL = URL(string: endpoint) else { throw DouyinError.badLink }
        var request = URLRequest(url: requestURL)
        request.setValue(ABogus.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(store.headers("douyin")["Referer"] ?? "https://www.douyin.com/", forHTTPHeaderField: "Referer")
        request.setValue(jar.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        for (key, value) in signHeaders { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw DouyinError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return try parseDetail(data)
    }

    /// Python urllib.parse.urlencode: quote_plus with safe `~` (letters,
    /// digits and `_.-~` pass, space becomes `+`).
    private static func formQuote(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "_.-~")
        return (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text)
            .replacingOccurrences(of: "%20", with: "+")
    }

    // MARK: Parsing (ported from dtk/platforms/douyin/parser.py)

    private static func parseDetail(_ data: Data) throws -> DouyinMedia {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DouyinError.api("响应不是 JSON")
        }
        if let code = root["status_code"] as? Int, code != 0 {
            throw DouyinError.api((root["status_msg"] as? String) ?? "status_code=\(code)")
        }
        guard let detail = root["aweme_detail"] as? [String: Any] else {
            throw DouyinError.api("响应里没有作品详情")
        }
        return try parseDetailDict(detail)
    }

    /// Parses a bare aweme_detail object (page-render fallback).
    static func parseDetailObject(_ data: Data) throws -> DouyinMedia {
        guard let detail = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DouyinError.api("页面数据不是 JSON")
        }
        return try parseDetailDict(detail)
    }

    private static func parseDetailDict(_ detail: [String: Any]) throws -> DouyinMedia {
        let title = (detail["desc"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = ((detail["author"] as? [String: Any])?["nickname"] as? String) ?? ""
        let headers = [
            "User-Agent": ABogus.userAgent,
            "Referer": ParserRulesStore.shared.headers("douyin")["Referer"] ?? "https://www.douyin.com/",
        ]

        // Image album （图文）: images[] with url_list; take the largest.
        if let images = detail["images"] as? [[String: Any]], !images.isEmpty {
            var urls: [URL] = []
            for image in images {
                let candidates = (image["url_list"] as? [String]) ?? []
                let download = (image["download_url_list"] as? [String]) ?? []
                if let pick = (download + candidates).compactMap(URL.init(string:)).first {
                    urls.append(pick)
                }
            }
            if !urls.isEmpty {
                return DouyinMedia(title: title, author: author, isAlbum: true,
                                   urls: urls, qualityLabel: "原图 \(urls.count) 张", headers: headers)
            }
        }

        guard let video = detail["video"] as? [String: Any] else { throw DouyinError.noMedia }

        // Highest-bitrate clean stream from bit_rate[].play_addr;
        // download_addr carries the watermark and is never used.
        // The default-quality cap (1080P/720P) prefers
        // the best gear at or under the cap; portrait
        // videos cap on the short side.
        var best: (url: URL, bitrate: Int, width: Int, height: Int)?
        if let gears = video["bit_rate"] as? [[String: Any]] {
            var candidates: [(url: URL, bitrate: Int, width: Int, height: Int)] = []
            for gear in gears {
                guard let addr = gear["play_addr"] as? [String: Any],
                      let list = addr["url_list"] as? [String],
                      let url = list.compactMap(URL.init(string:)).first else { continue }
                candidates.append((url, gear["bit_rate"] as? Int ?? 0,
                                   addr["width"] as? Int ?? 0, addr["height"] as? Int ?? 0))
            }
            if let cap = AppSettings.defaultQuality.heightCap {
                let under = candidates.filter { min($0.width, $0.height) <= cap }
                best = (under.isEmpty ? candidates : under).max(by: { $0.bitrate < $1.bitrate })
            } else {
                best = candidates.max(by: { $0.bitrate < $1.bitrate })
            }
        }
        if best == nil, let addr = video["play_addr"] as? [String: Any],
           let list = addr["url_list"] as? [String],
           let url = list.compactMap(URL.init(string:)).first {
            best = (url, 0, addr["width"] as? Int ?? 0, addr["height"] as? Int ?? 0)
        }
        guard let chosen = best else { throw DouyinError.noMedia }
        let label = chosen.height > 0 ? "\(chosen.height)p" : "最高清"
        return DouyinMedia(title: title, author: author, isAlbum: false,
                           urls: [chosen.url], qualityLabel: label, headers: headers)
    }
}
