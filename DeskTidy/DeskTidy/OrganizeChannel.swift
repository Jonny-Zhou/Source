import Foundation

/// DeskTidy → zContainer 宿主的整理请求通道。
///
/// 协议（v1）：通过 Zeus 应用组共享容器传递文件（与 SourceBox 同通道）。
/// - 请求：<group>/zContainer/DesktopOrganize/request.json
///   { "id": "<uuid>", "mode": "iosFirstByName", "ts": <epoch> }
/// - 结果：<group>/zContainer/DesktopOrganize/result.json
///   { "id": "<uuid>", "ok": true/false, "message": "...", "ts": <epoch> }
/// 宿主监听 request.json 变化（或在客体退出/回前台时检查），执行布局重排后写 result.json。
enum OrganizeChannel {
    enum Outcome {
        case success(String)
        case failure(String)
    }

    private struct Request: Codable {
        let id: String
        let mode: String
        let ts: Double
    }

    private struct Result: Codable {
        let id: String
        let ok: Bool
        let message: String?
        let ts: Double?
    }

    static func request() async -> Outcome {
        guard let dir = organizeDirectory() else {
            return .failure("未检测到 zContainer 应用组，请在 ZC 里打开本应用")
        }
        let id = UUID().uuidString
        let req = Request(id: id, mode: "iosFirstByName", ts: Date().timeIntervalSince1970)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(req)
            try data.write(to: dir.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            return .failure("发送请求失败：\(error.localizedDescription)")
        }
        // 等宿主回写结果，最多 20 秒。
        let resultURL = dir.appendingPathComponent("result.json")
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let data = try? Data(contentsOf: resultURL),
               let res = try? JSONDecoder().decode(Result.self, from: data),
               res.id == id {
                return res.ok
                    ? .success(res.message ?? "整理完成，回到桌面看看")
                    : .failure(res.message ?? "宿主整理失败")
            }
        }
        return .failure("请求已发送，宿主暂未响应（ZC 需支持桌面整理通道）")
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
