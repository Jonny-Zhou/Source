import Foundation

/// Widget → zContainer 宿主的签名小组件通道。
///
/// 通道：Zeus 应用组共享容器（与 DeskTidy / SourceBox 同路）。
/// 目录：<group>/zContainer/SigningWidget/
/// - 请求 request.json：
///   { "id": "<uuid>", "op": "listSignedApps" | "refreshAll" | "addWidget",
///     "wide": true/false（仅 addWidget）, "ts": <epoch> }
/// - 结果 result.json：{ "id": "<uuid>", "ok": true/false, "message": "...", "ts": <epoch> }
/// - 数据 apps.json（宿主写、本应用只读）：
///   { "updatedAt": <epoch>,
///     "apps": [{ "name", "bundleId", "daysRemaining": int, "iconURL": string|null }] }
///   按剩余天数升序。
///
/// 等待结果：listSignedApps / addWidget 最多 20 秒；refreshAll 最多 600 秒（续签慢）。
/// 宿主无响应（旧 ZC）→ 提示更新 ZC 到 2.0.0.51。详见 HOST-PROTOCOL.md。

struct SignedApp: Codable, Identifiable {
    let name: String
    let bundleId: String
    let daysRemaining: Int
    let iconURL: String?

    var id: String { bundleId.isEmpty ? name : bundleId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId) ?? ""
        daysRemaining = try c.decodeIfPresent(Int.self, forKey: .daysRemaining) ?? 0
        iconURL = try c.decodeIfPresent(String.self, forKey: .iconURL)
    }

    private enum CodingKeys: String, CodingKey { case name, bundleId, daysRemaining, iconURL }
}

struct SignedAppsFile: Codable {
    let updatedAt: Double
    let apps: [SignedApp]

    init(updatedAt: Double, apps: [SignedApp]) {
        self.updatedAt = updatedAt
        self.apps = apps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
        apps = try c.decodeIfPresent([SignedApp].self, forKey: .apps) ?? []
    }

    private enum CodingKeys: String, CodingKey { case updatedAt, apps }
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

enum SigningChannel {
    private struct BaseRequest: Codable {
        let id: String
        let op: String
        let ts: Double
    }

    private struct AddWidgetRequest: Codable {
        let id: String
        let op: String
        let wide: Bool
        let ts: Double
    }

    private struct HostResult: Codable {
        let id: String
        let ok: Bool
        let message: String?
        let ts: Double?
    }

    /// 查已签名应用：发 listSignedApps，成功后读宿主写的 apps.json。
    static func listSignedApps() async -> Result<SignedAppsFile, ChannelError> {
        let id = UUID().uuidString
        let req = BaseRequest(id: id, op: "listSignedApps", ts: Date().timeIntervalSince1970)
        switch await send(req, id: id, timeoutSeconds: 20) {
        case .failure(let error):
            return .failure(error)
        case .success:
            return .success(await readAppsFile())
        }
    }

    /// 续签全部：续签慢，最多等 600 秒。成功后重新查一遍列表。
    static func refreshAll() async -> Result<SignedAppsFile, ChannelError> {
        let id = UUID().uuidString
        let req = BaseRequest(id: id, op: "refreshAll", ts: Date().timeIntervalSince1970)
        switch await send(req, id: id, timeoutSeconds: 600) {
        case .failure(let error):
            return .failure(error)
        case .success:
            switch await listSignedApps() {
            case .success(let file):
                return .success(file)
            case .failure:
                // 续签已成功，列表刷新失败时退回直读 apps.json。
                return .success(await readAppsFile())
            }
        }
    }

    /// 把小组件加到 ZC 桌面。wide=false 为 2×2，true 为 4×2 横版。
    static func addWidget(wide: Bool) async -> Result<String, ChannelError> {
        let id = UUID().uuidString
        let req = AddWidgetRequest(id: id, op: "addWidget", wide: wide,
                                   ts: Date().timeIntervalSince1970)
        switch await send(req, id: id, timeoutSeconds: 20) {
        case .failure(let error):
            return .failure(error)
        case .success(let result):
            return .success(result.message ?? "已添加到桌面，回到桌面看看")
        }
    }

    /// 读 apps.json；宿主刚回成功时文件可能稍晚落盘，短重试几次。
    /// 读不到时按空列表处理（宿主无签名应用时可能不写文件）。
    private static func readAppsFile() async -> SignedAppsFile {
        guard let dir = signingDirectory() else {
            return SignedAppsFile(updatedAt: Date().timeIntervalSince1970, apps: [])
        }
        let url = dir.appendingPathComponent("apps.json")
        for _ in 0..<5 {
            if let data = try? Data(contentsOf: url),
               let file = try? JSONDecoder().decode(SignedAppsFile.self, from: data) {
                return file
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return SignedAppsFile(updatedAt: Date().timeIntervalSince1970, apps: [])
    }

    private static func send<Req: Codable>(_ request: Req, id: String,
                                           timeoutSeconds: Int) async -> Result<HostResult, ChannelError> {
        guard let dir = signingDirectory() else { return .failure(.noGroup) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(request)
            try data.write(to: dir.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            return .failure(.io("发送请求失败：\(error.localizedDescription)"))
        }
        // 等宿主回写结果，每 0.5 秒查一次。
        let resultURL = dir.appendingPathComponent("result.json")
        for _ in 0..<(timeoutSeconds * 2) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let data = try? Data(contentsOf: resultURL),
                  let result = try? JSONDecoder().decode(HostResult.self, from: data),
                  result.id == id else { continue }
            if result.ok { return .success(result) }
            let message = result.message ?? "宿主处理失败"
            return .failure(isUnsupported(message) ? .needsHostUpdate : .hostFailure(message))
        }
        return .failure(.needsHostUpdate)
    }

    private static func isUnsupported(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return message.contains("不支持") || message.contains("未知")
            || lowered.contains("unsupported") || lowered.contains("unknown")
    }

    private static func signingDirectory() -> URL? {
        guard let root = zeusGroupRoot() else { return nil }
        return root
            .appendingPathComponent("zContainer", isDirectory: true)
            .appendingPathComponent("SigningWidget", isDirectory: true)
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
            kSecAttrAccount as String: "widget-bundle-seed",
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
