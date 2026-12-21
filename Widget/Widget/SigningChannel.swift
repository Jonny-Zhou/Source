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
///     "apps": [{ "name", "bundleId", "daysRemaining": int,
///                "refreshedAt": <epoch>, "expiresAt": <epoch>,
///                "iconFile": "icons/<bundleId>.png" | null,
///                "iconURL": string|null }] }
///   按剩余天数升序。图标文件在同目录 icons/ 下（宿主写 PNG，
///   本应用只读）；refreshedAt/expiresAt 是签名跨度，天数与
///   圆环按 SideStore 的日历天数算法在本应用现算（1.0.5）。
///
/// 实时（1.0.5）：listSignedApps 最多发 3 次请求（每次等 6 秒），
/// 宿主漏掉一次文件事件也能补上；三次都没等到结果时退回直读
/// apps.json 快照并标记宿主未响应，界面明说显示的是最近数据，
/// 不静默停在旧数上。界面另有快照轮询（见 ContentView）。
/// 宿主无响应且无快照（旧 ZC）→ 提示更新 ZC。详见 HOST-PROTOCOL.md。

struct SignedApp: Codable, Identifiable {
    let name: String
    let bundleId: String
    let daysRemaining: Int
    let refreshedAt: Double?
    let expiresAt: Double?
    let iconFile: String?
    let iconURL: String?

    var id: String { bundleId.isEmpty ? name : bundleId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId) ?? ""
        daysRemaining = try c.decodeIfPresent(Int.self, forKey: .daysRemaining) ?? 0
        refreshedAt = try c.decodeIfPresent(Double.self, forKey: .refreshedAt)
        expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt)
        iconFile = try c.decodeIfPresent(String.self, forKey: .iconFile)
        iconURL = try c.decodeIfPresent(String.self, forKey: .iconURL)
    }

    private enum CodingKeys: String, CodingKey {
        case name, bundleId, daysRemaining, refreshedAt, expiresAt, iconFile, iconURL
    }

    /// 剩余天数现算：有到期时刻就按 SideStore 的日历天数算法
    /// （起始日到起始日）对当前时间算，快照稍旧天数也不停在旧值；
    /// 没有到期时刻（旧宿主）退回快照里的 daysRemaining。
    func liveDaysRemaining(now: Date = Date()) -> Int {
        guard let expiresAt else { return daysRemaining }
        return Self.calendarDays(from: now, to: Date(timeIntervalSince1970: expiresAt))
    }

    /// 是否已过期：SideStore 的判法是当前时刻过了到期时刻。
    func isExpired(now: Date = Date()) -> Bool {
        guard let expiresAt else { return daysRemaining <= 0 }
        return now > Date(timeIntervalSince1970: expiresAt)
    }

    /// 圆环分数：有签名跨度就按 SideStore 的 Countdown
    /// （剩余天数 / 跨度天数），没有退回天数 / 7。
    func ringFraction(now: Date = Date()) -> Double {
        if let refreshedAt, let expiresAt {
            let span = Self.calendarDays(
                from: Date(timeIntervalSince1970: refreshedAt),
                to: Date(timeIntervalSince1970: expiresAt))
            if span > 0 {
                return min(max(Double(liveDaysRemaining(now: now)) / Double(span), 0), 1)
            }
        }
        return min(max(Double(liveDaysRemaining(now: now)), 0), 7) / 7
    }

    private static func calendarDays(from: Date, to: Date) -> Int {
        let start = Calendar.current.startOfDay(for: from)
        let end = Calendar.current.startOfDay(for: to)
        return Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
    }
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

/// 一次列表读取的结果：数据 + 宿主这次有没有真回话。
/// 宿主没回话时数据来自 apps.json 快照，界面要明说。
struct ListResult {
    let file: SignedAppsFile
    let hostResponded: Bool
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

/// 诊断日志：写客体 Documents/Logs/Widget.log，空状态时把
/// 最近一次读取的诊断摘要显示出来，一眼看出卡在哪一步。
enum WidgetLog {
    private static let queue = DispatchQueue(label: "widget.log")

    static func log(_ message: String) {
        queue.async {
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let dir = docs.appendingPathComponent("Logs", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("Widget.log")
            let formatter = ISO8601DateFormatter()
            let line = "\(formatter.string(from: Date())) \(message)\n"
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

enum SigningChannel {
    /// 最近一次读取的诊断摘要（空状态时显示）。
    private(set) static var lastDiagnostics = "尚未读取"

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

    /// 查已签名应用：发 listSignedApps 让宿主现读 SideStore 库回写，
    /// 最多发 3 次（每次等 6 秒）补漏掉的文件事件；三次都没等到
    /// 结果就直读 apps.json 快照并标记宿主未响应，快照也没有才报错。
    static func listSignedApps() async -> Result<ListResult, ChannelError> {
        var lastError: ChannelError = .needsHostUpdate
        for attempt in 1...3 {
            let id = UUID().uuidString
            let req = BaseRequest(id: id, op: "listSignedApps", ts: Date().timeIntervalSince1970)
            WidgetLog.log("listSignedApps attempt=\(attempt) id=\(id)")
            switch await send(req, id: id, timeoutSeconds: 6) {
            case .success:
                let file = await readAppsFile()
                WidgetLog.log("listSignedApps ok attempt=\(attempt) apps=\(file.apps.count) updatedAt=\(file.updatedAt)")
                return .success(ListResult(file: file, hostResponded: true))
            case .failure(let error):
                lastError = error
                WidgetLog.log("listSignedApps attempt=\(attempt) failed: \(error.displayMessage)")
                // 宿主明确回了话（失败/不支持）就不重试；只有超时才补发。
                if case .needsHostUpdate = error {
                    continue
                }
                lastDiagnostics = "请求失败：\(error.displayMessage)"
                return .failure(error)
            }
        }
        if let snapshot = await readSnapshot() {
            lastDiagnostics = "宿主未响应，显示快照：\(snapshot.apps.count) 个应用"
            WidgetLog.log("listSignedApps fallback snapshot apps=\(snapshot.apps.count) updatedAt=\(snapshot.updatedAt)")
            return .success(ListResult(file: snapshot, hostResponded: false))
        }
        lastDiagnostics = "请求失败：\(lastError.displayMessage)"
        return .failure(lastError)
    }

    /// 续签全部：续签慢，最多等 600 秒。成功后重新查一遍列表。
    static func refreshAll() async -> Result<ListResult, ChannelError> {
        let id = UUID().uuidString
        let req = BaseRequest(id: id, op: "refreshAll", ts: Date().timeIntervalSince1970)
        switch await send(req, id: id, timeoutSeconds: 600) {
        case .failure(let error):
            return .failure(error)
        case .success:
            switch await listSignedApps() {
            case .success(let result):
                return .success(result)
            case .failure:
                // 续签已成功，列表刷新失败时退回直读 apps.json。
                if let snapshot = await readSnapshot() {
                    return .success(ListResult(file: snapshot, hostResponded: true))
                }
                return .success(ListResult(
                    file: SignedAppsFile(updatedAt: Date().timeIntervalSince1970, apps: []),
                    hostResponded: true))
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

    /// 快照指纹（修改时间+大小）：界面轮询它，变了就重读快照，
    /// 宿主自己重写 apps.json（续签完成、回前台重读）时界面跟上。
    static func snapshotStamp() -> String? {
        guard let dir = signingDirectory() else { return nil }
        let url = dir.appendingPathComponent("apps.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        return "\(mtime)-\(size)"
    }

    /// 直读 apps.json 快照（不发请求）：轮询与超时兜底用。
    static func readSnapshot() async -> SignedAppsFile? {
        guard let dir = signingDirectory() else { return nil }
        let url = dir.appendingPathComponent("apps.json")
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(SignedAppsFile.self, from: data) else {
            return nil
        }
        return file
    }

    /// 应用的真实图标文件（宿主写在 SigningWidget/icons/ 下的 PNG）。
    /// iconFile 只认相对路径，带 .. 的一律不认。
    static func iconFileURL(for app: SignedApp) -> URL? {
        guard let iconFile = app.iconFile, !iconFile.isEmpty,
              !iconFile.contains(".."), !iconFile.hasPrefix("/"),
              let dir = signingDirectory() else { return nil }
        let url = dir.appendingPathComponent(iconFile)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 读 apps.json；宿主刚回成功时文件可能稍晚落盘，短重试几次。
    /// 读不到时按空列表处理（宿主无签名应用时可能不写文件）。
    private static func readAppsFile() async -> SignedAppsFile {
        guard let dir = signingDirectory() else {
            lastDiagnostics = "未找到 zContainer 应用组"
            WidgetLog.log("readAppsFile: no group root")
            return SignedAppsFile(updatedAt: Date().timeIntervalSince1970, apps: [])
        }
        let url = dir.appendingPathComponent("apps.json")
        var lastError = "文件不存在"
        for _ in 0..<5 {
            if let data = try? Data(contentsOf: url) {
                do {
                    let file = try JSONDecoder().decode(SignedAppsFile.self, from: data)
                    let when = file.updatedAt > 0
                        ? Date(timeIntervalSince1970: file.updatedAt).formatted(date: .omitted, time: .shortened)
                        : "未知"
                    lastDiagnostics = "宿主数据：\(file.apps.count) 个应用，更新于 \(when)"
                    WidgetLog.log("readAppsFile ok path=\(url.path) apps=\(file.apps.count)")
                    return file
                } catch {
                    lastError = "解析失败：\(error.localizedDescription)"
                }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        lastDiagnostics = "读不到宿主数据（\(lastError)）"
        WidgetLog.log("readAppsFile failed path=\(url.path): \(lastError)")
        return SignedAppsFile(updatedAt: Date().timeIntervalSince1970, apps: [])
    }

    private static func send<Req: Codable>(_ request: Req, id: String,
                                           timeoutSeconds: Double) async -> Result<HostResult, ChannelError> {
        guard let dir = signingDirectory() else { return .failure(.noGroup) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(request)
            try data.write(to: dir.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            return .failure(.io("发送请求失败：\(error.localizedDescription)"))
        }
        // 等宿主回写结果，每 0.25 秒查一次。
        let resultURL = dir.appendingPathComponent("result.json")
        let steps = max(Int(timeoutSeconds * 4), 1)
        for _ in 0..<steps {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let data = try? Data(contentsOf: resultURL),
                  let result = try? JSONDecoder().decode(HostResult.self, from: data),
                  result.id == id else { continue }
            WidgetLog.log("host result id=\(id) ok=\(result.ok) message=\(result.message ?? "-")")
            if result.ok { return .success(result) }
            let message = result.message ?? "宿主处理失败"
            return .failure(isUnsupported(message) ? .needsHostUpdate : .hostFailure(message))
        }
        WidgetLog.log("host result timeout id=\(id) after \(timeoutSeconds)s dir=\(dir.path)")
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
        let team = teamIdentifier()
        WidgetLog.log("teamIdentifier=\(team ?? "nil")")
        if let team {
            candidates.append(base + "." + team)
        }
        candidates.append(base)
        var first: URL?
        for candidate in candidates {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) else {
                WidgetLog.log("group candidate \(candidate): no container")
                continue
            }
            if first == nil { first = url }
            let manifest = url
                .appendingPathComponent("zContainer", isDirectory: true)
                .appendingPathComponent("Apps.json")
            let hasManifest = fm.fileExists(atPath: manifest.path)
            WidgetLog.log("group candidate \(candidate): \(url.path) Apps.json=\(hasManifest ? "yes" : "no")")
            if hasManifest { return url }
        }
        WidgetLog.log("group root fallback: \(first?.path ?? "nil")")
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
