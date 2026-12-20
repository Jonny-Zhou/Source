import Foundation

/// DeskTidy → zContainer 宿主的桌面整理通道（协议 v2）。
///
/// 通道：Zeus 应用组共享容器（与 SourceBox 同路）。
/// - 请求：<group>/zContainer/DesktopOrganize/request.json
///   查应用：{ "id": "<uuid>", "op": "listApps", "ts": <epoch> }
///   设布局：{ "id": "<uuid>", "op": "applyLayout",
///             "layout": { "pages": [[itemId, ...], ...],
///                         "folders": { "<fid>": { "name": "...", "items": [itemId, ...] } } },
///             "ts": <epoch> }（dock 不传 = 不变）
/// - 结果：<group>/zContainer/DesktopOrganize/result.json
///   { "id": "<uuid>", "ok": true/false, "message": "...", "ts": <epoch> }
///   listApps 成功时另带 data：{ "hostVersion": "2.0.0.51",
///     "apps": [{ "key", "name", "bundleId", "isAndroid", "installedAt",
///                "lastLaunchedAt", "launchCount", "category" }],
///     "layout": { "pages": [[ids]], "dock": [ids],
///                 "folders": { fid: { "name", "items": [ids] } } } }
/// - itemId 格式："app:<key>" | "settings" | "sidestore" | "folder:<fid>"；
///   新文件夹 fid 用 "dt-<uuid>" 小写。
///
/// 宿主只提供通用桌面接口，整理逻辑全在 DeskTidy 侧。详见 HOST-PROTOCOL.md。

struct HostApp: Codable, Identifiable {
    let key: String
    let name: String
    let bundleId: String?
    let isAndroid: Bool
    let installedAt: Double?
    let lastLaunchedAt: Double?
    let launchCount: Int?
    let category: String?

    var id: String { key }
    var itemId: String { "app:\(key)" }
}

struct HostFolder: Codable, Equatable {
    var name: String
    var items: [String]
}

struct HostLayout: Codable {
    var pages: [[String]]
    var dock: [String]
    var folders: [String: HostFolder]

    init(pages: [[String]], dock: [String], folders: [String: HostFolder]) {
        self.pages = pages
        self.dock = dock
        self.folders = folders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pages = try c.decodeIfPresent([[String]].self, forKey: .pages) ?? []
        dock = try c.decodeIfPresent([String].self, forKey: .dock) ?? []
        folders = try c.decodeIfPresent([String: HostFolder].self, forKey: .folders) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case pages, dock, folders }
}

struct HostSnapshot: Codable {
    let hostVersion: String?
    let apps: [HostApp]
    let layout: HostLayout
}

enum ChannelError: Error {
    /// 未检测到 zContainer 应用组（不在 ZC 里打开）。
    case noGroup
    /// 宿主超时未回，或明确回不支持 → 需要更新 ZC。
    case needsHostUpdate
    /// 宿主回了失败，带宿主 message。
    case hostFailure(String)
    /// 本地读写失败。
    case io(String)

    var displayMessage: String {
        switch self {
        case .noGroup:
            return "未检测到 zContainer 应用组，请在 ZC 里打开本应用"
        case .needsHostUpdate:
            return "请先把 ZC 更新到 2.0.0.51"
        case .hostFailure(let message):
            return message
        case .io(let message):
            return message
        }
    }
}

enum OrganizeChannel {
    private struct ListRequest: Codable {
        let id: String
        let op: String
        let ts: Double
    }

    private struct ApplyLayoutBody: Codable {
        let pages: [[String]]
        let folders: [String: HostFolder]
    }

    private struct ApplyRequest: Codable {
        let id: String
        let op: String
        let layout: ApplyLayoutBody
        let ts: Double
    }

    private struct HostResult: Codable {
        let id: String
        let ok: Bool
        let message: String?
        let ts: Double?
        let data: HostSnapshot?
    }

    /// 查应用与当前布局。
    static func listApps() async -> Result<HostSnapshot, ChannelError> {
        let id = UUID().uuidString
        let req = ListRequest(id: id, op: "listApps", ts: Date().timeIntervalSince1970)
        switch await send(req, id: id) {
        case .failure(let error):
            return .failure(error)
        case .success(let result):
            guard let data = result.data else { return .failure(.needsHostUpdate) }
            return .success(data)
        }
    }

    /// 设布局（dock 不传 = 不变），成功时回宿主 message。
    static func applyLayout(pages: [[String]],
                            folders: [String: HostFolder]) async -> Result<String, ChannelError> {
        let id = UUID().uuidString
        let req = ApplyRequest(id: id, op: "applyLayout",
                               layout: ApplyLayoutBody(pages: pages, folders: folders),
                               ts: Date().timeIntervalSince1970)
        switch await send(req, id: id) {
        case .failure(let error):
            return .failure(error)
        case .success(let result):
            return .success(result.message ?? "整理完成，回到桌面看看")
        }
    }

    private static func send<Req: Codable>(_ request: Req, id: String) async -> Result<HostResult, ChannelError> {
        guard let dir = organizeDirectory() else { return .failure(.noGroup) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(request)
            try data.write(to: dir.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            return .failure(.io("发送请求失败：\(error.localizedDescription)"))
        }
        // 等宿主回写结果，最多 20 秒。
        let resultURL = dir.appendingPathComponent("result.json")
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let data = try? Data(contentsOf: resultURL),
                  let result = try? JSONDecoder().decode(HostResult.self, from: data),
                  result.id == id else { continue }
            if result.ok { return .success(result) }
            let message = result.message ?? "宿主整理失败"
            return .failure(isUnsupported(message) ? .needsHostUpdate : .hostFailure(message))
        }
        return .failure(.needsHostUpdate)
    }

    private static func isUnsupported(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return message.contains("不支持") || message.contains("未知")
            || lowered.contains("unsupported") || lowered.contains("unknown")
    }

    private static func organizeDirectory() -> URL? {
        guard let root = zeusGroupRoot() else { return nil }
        return root
            .appendingPathComponent("zContainer", isDirectory: true)
            .appendingPathComponent("DesktopOrganize", isDirectory: true)
    }

    private static func zeusGroupRoot() -> URL? {
        let fm = FileManager.default
        let base = "group.app.reiko.zeus"
        var candidates: [String] = []
        if let team = teamIdentifier() {
            candidates.append(base + "." + team)
        }
        candidates.append(base)
        var first: URL?
        for candidate in candidates {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) else { continue }
            if first == nil { first = url }
            let manifest = url
                .appendingPathComponent("zContainer", isDirectory: true)
                .appendingPathComponent("Apps.json")
            if fm.fileExists(atPath: manifest.path) { return url }
        }
        return first
    }

    private static func teamIdentifier() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "desktidy-bundle-seed",
            kSecAttrService as String: "",
            kSecReturnAttributes as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            status = SecItemAdd(query as CFDictionary, &result)
        }
        guard status == errSecSuccess, let dict = result as? [String: Any] else { return nil }
        SecItemDelete(query as CFDictionary)
        guard let accessGroup = dict[kSecAttrAccessGroup as String] as? String else { return nil }
        return accessGroup.components(separatedBy: ".").first
    }
}
