import Foundation
import UIKit
import Security

// MARK: - zContainer 宿主桥（0.3.39 引入，0.3.40 停用，0.3.42 说明格式修正）
//
// 0.3.40 起 Mimic 是独立真桌面，不再依赖 ZC 桌面接口
// （Jonny 2026-12-21 16:49 CST「没这个必要」）：不拉宿主
// 快照、不回写宿主布局，布局只存 Mimic 自有持久化；
// 图标与 Dock 一律按 URL scheme 真启动设备上的应用
// （canOpenURL 探活，失败回退演示缩放窗口），在 ZC 里
// 运行时同样走 scheme。宿主通道代码保留但默认不走
// （enabled=false），需要时改回 true 即可恢复。

struct HostAppInfo: Codable, Identifiable {
    let key: String
    let name: String
    let bundleId: String?
    let isAndroid: Bool
    let installedAt: Double?
    let lastLaunchedAt: Double?
    let launchCount: Int?
    let category: String?

    var id: String { key }
}

struct HostFolderInfo: Codable {
    var name: String
    var items: [String]
}

struct HostLayoutInfo: Codable {
    var pages: [[String]]
    var dock: [String]
    var folders: [String: HostFolderInfo]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pages = try c.decodeIfPresent([[String]].self, forKey: .pages) ?? []
        dock = try c.decodeIfPresent([String].self, forKey: .dock) ?? []
        folders = try c.decodeIfPresent([String: HostFolderInfo].self, forKey: .folders) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case pages, dock, folders }
}

struct HostSnapshotInfo: Codable {
    let hostVersion: String?
    let apps: [HostAppInfo]
    let layout: HostLayoutInfo
}

enum HostBridge {
    private struct Request: Codable {
        let id: String
        let op: String
        let ts: Double
    }

    private struct ApplyBody: Codable {
        let pages: [[String]]
        let folders: [String: HostFolderInfo]
    }

    private struct ApplyRequest: Codable {
        let id: String
        let op: String
        let layout: ApplyBody
        let ts: Double
    }

    private struct Result: Codable {
        let id: String
        let ok: Bool
        let message: String?
        let ts: Double?
        let data: HostSnapshotInfo?
    }

    /// 宿主通道总开关（0.3.40 默认关：独立桌面，不走 ZC 接口）
    static let enabled = false

    /// 真启动开关（0.3.41 默认关：种子图标桌面，点按走演示
    /// 缩放窗口，重点是 iOS 桌面手感与玻璃测试）
    static let realLaunchEnabled = false

    /// 是否在 ZC 里（应用组可达且有 Apps.json）；通道关闭时恒 false
    static var inHost: Bool { enabled && zeusGroupRoot() != nil }

    /// 查真实应用与当前布局（最多等 8 秒，超时回 nil 走演示目录）
    static func listApps() async -> HostSnapshotInfo? {
        guard enabled else { return nil }
        let id = UUID().uuidString
        guard let result = await send(Request(id: id, op: "listApps", ts: Date().timeIntervalSince1970), id: id, timeoutSeconds: 8),
              result.ok else { return nil }
        return result.data
    }

    /// 同步布局到宿主（pages/folders；dock 按协议不变）
    static func applyLayout(pages: [[String]], folders: [String: HostFolderInfo]) async -> Bool {
        guard enabled else { return false }
        let id = UUID().uuidString
        let req = ApplyRequest(id: id, op: "applyLayout",
                               layout: ApplyBody(pages: pages, folders: folders),
                               ts: Date().timeIntervalSince1970)
        guard let result = await send(req, id: id, timeoutSeconds: 8) else { return false }
        return result.ok
    }

    /// 是否在 ZC 里当客体运行（Zeus 应用组可达且有 Apps.json）。
    /// 与 enabled 无关：0.3.41 起仅用于编辑胶囊避让宿主状态栏。
    static let isGuestInZC: Bool = {
        guard let root = zeusGroupRoot() else { return false }
        let manifest = root
            .appendingPathComponent("zContainer", isDirectory: true)
            .appendingPathComponent("Apps.json")
        return FileManager.default.fileExists(atPath: manifest.path)
    }()

    /// 真启动（0.3.41 停用）：种子桌面不真启动，点按一律走
    /// 演示缩放窗口；scheme/宿主启动代码保留，改回下方守卫
    /// 即可恢复。返回 true 表示已发出真实启动。
    @MainActor
    static func launch(app: TestApp) -> Bool {
        guard realLaunchEnabled else { return false }
        if enabled, let key = app.hostKey {
            let encoded = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            if let url = URL(string: "zcontainer://livecontainer-launch?bundle-name=\(encoded)") {
                UIApplication.shared.open(url)
                MimicDragLog.write("host launch key=\(key)")
                return true
            }
            return false
        }
        if app.id == "settings" {
            // 独立桌面：走 Mimic 自有设置页（缩放窗口），不跳系统
            // 设置；宿主通道开启时才回 ZC 桌面
            if inHost, let url = URL(string: "zcontainer://livecontainer-launch?bundle-name=ui") {
                UIApplication.shared.open(url)
                return true
            }
            return false
        }
        if enabled, app.id == "sidestore" {
            if let url = URL(string: "zcontainer://livecontainer-launch?bundle-name=builtinSideStore") {
                UIApplication.shared.open(url)
                return true
            }
            return false
        }
        if let scheme = launchSchemes[app.id],
           let url = URL(string: scheme),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            MimicDragLog.write("scheme launch id=\(app.id) scheme=\(scheme)")
            return true
        }
        return false
    }

    /// 独立模式的真实启动 scheme（目录 id → scheme；需 Info.plist 声明查询）
    static let launchSchemes: [String: String] = [
        "wechat": "weixin://",
        "qq": "mqq://",
        "douyin": "snssdk1128://",
        "alipay": "alipays://",
        "taobao": "taobao://",
        "pinduoduo": "pinduoduo://",
        "jd": "openapp.jdmobile://",
        "meituan": "imeituan://",
        "eleme": "eleme://",
        "xiaohongshu": "xhsdiscover://",
        "bilibili": "bilibili://",
        "weibo": "sinaweibo://",
        "kuaishou": "kwai://",
        "amap": "iosamap://",
        "didi": "diditaxi://",
        "netease": "orpheus://",
        "qqmusic": "qqmusic://",
        "iqiyi": "iqiyi://",
        "tencentvideo": "txvideo://",
        "rail12306": "cn.12306://",
        "xianyu": "fleamarket://",
        "dewu": "dewuapp://",
        "photos": "photos-redirect://",
        "appstore": "itms-apps://",
        "maps": "maps://",
        "music": "music://",
    ]

    /// bundleId → 种子图标文件（宿主模式真实应用的图标匹配）
    static let iconFileByBundleId: [String: String] = [
        "com.tencent.xin": "wechat",
        "com.tencent.mqq": "qq",
        "com.ss.iphone.ugc.Aweme": "douyin",
        "com.alipay.iphoneclient": "alipay",
        "com.taobao.taobao4iphone": "taobao",
        "com.xunmeng.pinduoduo": "pinduoduo",
        "com.360buy.jdmobile": "jd",
        "com.meituan.imeituan": "meituan",
        "me.ele.ios.eleme": "eleme",
        "com.xingin.discover": "xiaohongshu",
        "tv.danmaku.bilianime": "bilibili",
        "com.sina.weibo": "weibo",
        "com.jiangjia.gif": "kuaishou",
        "com.autonavi.amap": "amap",
        "com.xiaojukeji.didi": "didi",
        "com.netease.cloudmusic": "netease",
        "com.tencent.QQMusic": "qqmusic",
        "com.qiyi.iphone": "iqiyi",
        "com.tencent.live4iphone": "tencentvideo",
        "com.MobileTicket": "rail12306",
        "com.taobao.fleamarket": "xianyu",
        "com.shizhuang.duapp": "dewu",
        "com.larus.nova": "doubao",
        "com.tencent.mm": "wechat",
        "com.tencent.mobileqq": "qq",
        "com.ss.android.ugc.aweme": "douyin",
        "com.eg.android.AlipayGphone": "alipay",
        "com.taobao.taobao": "taobao",
        "com.jingdong.app.mall": "jd",
        "com.sankuai.meituan": "meituan",
        "com.xingin.xhs": "xiaohongshu",
        "tv.danmaku.bili": "bilibili",
        "com.autonavi.minimap": "amap",
    ]

    // MARK: 通道

    private static func send<Req: Codable>(_ request: Req, id: String, timeoutSeconds: Int) async -> Result? {
        guard let dir = organizeDirectory() else { return nil }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(request)
            try data.write(to: dir.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            return nil
        }
        let resultURL = dir.appendingPathComponent("result.json")
        for _ in 0..<(timeoutSeconds * 2) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let data = try? Data(contentsOf: resultURL),
                  let result = try? JSONDecoder().decode(Result.self, from: data),
                  result.id == id else { continue }
            return result
        }
        return nil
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
            kSecAttrAccount as String: "mimicstore-bundle-seed",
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
