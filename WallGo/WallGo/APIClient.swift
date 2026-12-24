// WallGo（壁纸走起）— Wallhaven API 客户端。
// 限流 45 次/分钟：请求串行节流（间隔 ≥1.4s）+ 响应内存缓存；
// 429 退避重试一次；401 提示 key 无效；网络失败提示可能需代理。
// 竖屏参数 2026-12-24 实测：ratios=portrait + atleast=1080x1920 全竖屏可靠
// （ratios=9x16 精确比例池子太小，atleast 单独用不定向）。
import Foundation

enum APIError: LocalizedError {
    case rateLimited
    case unauthorized
    case network(String)
    case serverError(Int)
    case dataError

    var errorDescription: String? {
        switch self {
        case .rateLimited:
            return "请求太频繁了（Wallhaven 限 45 次/分钟），稍等一会儿再刷。"
        case .unauthorized:
            return "API key 无效或已失效，去设置里检查一下 key。"
        case .network:
            return "连不上 Wallhaven。国内网络可能需要代理，挂上代理再试。"
        case .serverError(let code):
            return "Wallhaven 服务器出错了（HTTP \(code)），稍后再试。"
        case .dataError:
            return "Wallhaven 返回的数据看不懂，可能是代理节点拦截或改写了响应。换个节点或稍后再试。"
        }
    }
}

actor APIClient {
    static let shared = APIClient()
    private var lastRequestAt: Date = .distantPast
    private var cache: [String: (Date, SearchResponse)] = [:]

    func search(query: FeedQuery, purity: String, apiKey: String?,
                page: Int, seed: String?) async throws -> SearchResponse {
        var comps = URLComponents(string: "https://wallhaven.cc/api/v1/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "categories", value: query.categories),
            URLQueryItem(name: "purity", value: purity),
            URLQueryItem(name: "sorting", value: query.sorting),
            URLQueryItem(name: "page", value: String(page)),
        ]
        // 方向筛选实测（2026-12-24）：ratios=portrait/landscape 全对向；
        // atleast 单独用不定向，只作清晰度下限。全部不带 ratios/atleast。
        switch query.orientation {
        case .portrait:
            items.append(URLQueryItem(name: "ratios", value: "portrait"))
        case .landscape:
            items.append(URLQueryItem(name: "ratios", value: "landscape"))
        case .all:
            break
        }
        // 分辨率单选：全部不带 atleast，其余按档 atleast 作下限
        if query.resolution != .all {
            items.append(URLQueryItem(name: "atleast",
                                      value: query.resolution.atleast(for: query.orientation)))
        }
        if query.sorting == "toplist" {
            items.append(URLQueryItem(name: "topRange", value: "1M"))
        }
        if query.sorting == "random", let seed, !seed.isEmpty {
            items.append(URLQueryItem(name: "seed", value: seed))
        }
        let keyword = query.keyword.trimmingCharacters(in: .whitespaces)
        if !keyword.isEmpty {
            items.append(URLQueryItem(name: "q", value: keyword))
        }
        comps.queryItems = items
        guard let url = comps.url else { throw APIError.dataError }

        let cacheKey = url.absoluteString + "|purity=\(purity)|key=\(apiKey != nil)"
        if page == 1, query.sorting != "random",
           let hit = cache[cacheKey], Date().timeIntervalSince(hit.0) < 300 {
            return hit.1
        }

        let response = try await fetch(url: url, apiKey: apiKey, retriesLeft: 1)
        if page == 1, query.sorting != "random" {
            cache[cacheKey] = (Date(), response)
        }
        AppLog.shared.log("api search sorting=\(query.sorting) cat=\(query.categories) orient=\(query.orientation.rawValue) res=\(query.resolution.rawValue) purity=\(purity) page=\(page) got=\(response.data.count) total=\(response.meta.total)")
        return response
    }

    private func fetch(url: URL, apiKey: String?, retriesLeft: Int) async throws -> SearchResponse {
        // 节流：与上次请求至少间隔 1.4s（45/min 上限内留余量）
        let wait = 1.4 - Date().timeIntervalSince(lastRequestAt)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        lastRequestAt = Date()

        var req = URLRequest(url: url, timeoutInterval: 25)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("WallGo/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        }
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            AppLog.shared.log("api network error: \(error.localizedDescription)")
            throw APIError.network(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.dataError }
        switch http.statusCode {
        case 200..<300:
            // 200 但不是 JSON（多半代理拦截页/挑战页）：记下形态，重试一次
            let head = String(decoding: data.prefix(200), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if head.hasPrefix("<") {
                AppLog.shared.log("api non-json 200 contentType=\(http.value(forHTTPHeaderField: "Content-Type") ?? "-") bytes=\(data.count) head=\(head.prefix(80))")
                if retriesLeft > 0 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    return try await fetch(url: url, apiKey: apiKey, retriesLeft: retriesLeft - 1)
                }
                throw APIError.dataError
            }
            // 200 带 error 对象（实测无效 key 形态 {"error":"Unauthorized"}）
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let message = obj["error"] as? String {
                AppLog.shared.log("api error object: \(message)")
                if message.localizedCaseInsensitiveContains("unauthorized") {
                    throw APIError.unauthorized
                }
                throw APIError.dataError
            }
            do {
                return try JSONDecoder().decode(SearchResponse.self, from: data)
            } catch {
                AppLog.shared.log("api decode error: \(Self.describe(error)) bytes=\(data.count)")
                if retriesLeft > 0 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    return try await fetch(url: url, apiKey: apiKey, retriesLeft: retriesLeft - 1)
                }
                throw APIError.dataError
            }
        case 401:
            AppLog.shared.log("api 401 unauthorized")
            throw APIError.unauthorized
        case 429:
            AppLog.shared.log("api 429 rate limited retriesLeft=\(retriesLeft)")
            if retriesLeft > 0 {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                return try await fetch(url: url, apiKey: apiKey, retriesLeft: retriesLeft - 1)
            }
            throw APIError.rateLimited
        default:
            AppLog.shared.log("api http \(http.statusCode)")
            throw APIError.serverError(http.statusCode)
        }
    }

    /// 解码失败写清具体字段路径，方便真机日志定位。
    private static func describe(_ error: Error) -> String {
        guard let e = error as? DecodingError else { return "\(error)" }
        func path(_ ctx: DecodingError.Context) -> String {
            ctx.codingPath.map(\.stringValue).joined(separator: ".")
        }
        switch e {
        case .keyNotFound(let key, let ctx):
            return "keyNotFound \(path(ctx)).\(key.stringValue)"
        case .typeMismatch(let type, let ctx):
            return "typeMismatch \(path(ctx)) expected \(type)"
        case .valueNotFound(let type, let ctx):
            return "valueNotFound \(path(ctx)) expected \(type)"
        case .dataCorrupted(let ctx):
            return "dataCorrupted \(path(ctx)) \(ctx.debugDescription)"
        @unknown default:
            return "\(e)"
        }
    }
}
