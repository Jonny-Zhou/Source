// WallGo（壁纸走起）— 设置：API key 只存本机 Keychain，绝不内置、绝不上传；
// 纯净度开关默认全关（锁 SFW），无 key 时 sketchy/NSFW 不生效。
import Foundation
import Security

final class SettingsStore: ObservableObject {
    @Published private(set) var hasKey: Bool
    /// 内容范围三档开关（Jonny 2026-12-24）：SFW 也可关（需 key）；
    /// 没填 key 时 SFW 开、另两档灰色不可调。
    /// 不持久化跨启动（Jonny 2026-12-24）：每次启动恢复默认，
    /// 只开 SFW、Sketchy/NSFW 关。设置页与分类行同一状态。
    @Published var sfwEnabled: Bool
    @Published var sketchyEnabled: Bool
    @Published var nsfwEnabled: Bool
    /// 详情页预览画质（Jonny 2026-12-24 追加）：标清=thumbs.orig 快速预览，
    /// 原图=path 原图。下载永远下原图，不受此选项影响。默认标清。
    /// 方向筛选（Jonny 2026-12-24 追加）：竖屏/横屏/全部，默认竖屏；
    /// 首页与分类筛选区共用，收藏页不受影响。
    @Published var orientation: Orientation {
        didSet { UserDefaults.standard.set(orientation.rawValue, forKey: "orientation") }
    }
    /// 分辨率筛选（Jonny 2026-12-24）：全部/1080P/2K/4K 单选；
    /// 首页/探索同步，默认 1080P。
    @Published var resolutionTier: ResolutionTier {
        didSet { UserDefaults.standard.set(resolutionTier.rawValue, forKey: "resolutionTier") }
    }
    /// 胶囊上的分辨率文案。
    var resolutionTitle: String { resolutionTier.title }
    /// 网格预览图三档（Jonny 2026-12-24）：标清默认/原图/渐进。
    @Published var gridPreviewMode: GridPreviewMode {
        didSet { UserDefaults.standard.set(gridPreviewMode.rawValue, forKey: "gridPreviewMode") }
    }
    /// 详情自动加载原图（Jonny 2026-12-24）：默认开，缩略图占位原图后台换上；
    /// 关后详情出「显示原图」按钮手动点。
    @Published var detailAutoOriginal: Bool {
        didSet { UserDefaults.standard.set(detailAutoOriginal, forKey: "detailAutoOriginal") }
    }
    /// 探索页分类三开关通用/动漫/人物（Jonny 2026-12-24）：默认全开。
    /// 首页与探索两套独立状态，不共用（Jonny 2026-12-24：「首页是首页，探索是探索」）。
    @Published var categoryGeneral: Bool {
        didSet { UserDefaults.standard.set(categoryGeneral, forKey: "categoryGeneral") }
    }
    @Published var categoryAnime: Bool {
        didSet { UserDefaults.standard.set(categoryAnime, forKey: "categoryAnime") }
    }
    @Published var categoryPeople: Bool {
        didSet { UserDefaults.standard.set(categoryPeople, forKey: "categoryPeople") }
    }
    /// 首页分类三开关（1.0.6）：与探索页独立，默认全开。
    @Published var homeCategoryGeneral: Bool {
        didSet { UserDefaults.standard.set(homeCategoryGeneral, forKey: "homeCategoryGeneral") }
    }
    @Published var homeCategoryAnime: Bool {
        didSet { UserDefaults.standard.set(homeCategoryAnime, forKey: "homeCategoryAnime") }
    }
    @Published var homeCategoryPeople: Bool {
        didSet { UserDefaults.standard.set(homeCategoryPeople, forKey: "homeCategoryPeople") }
    }

    init() {
        hasKey = Keychain.load() != nil
        // 档位每次启动恢复默认（不读旧持久化值）
        sfwEnabled = true
        sketchyEnabled = false
        nsfwEnabled = false
        gridPreviewMode = GridPreviewMode(
            rawValue: UserDefaults.standard.string(forKey: "gridPreviewMode") ?? "") ?? .standard
        detailAutoOriginal = UserDefaults.standard.object(forKey: "detailAutoOriginal") as? Bool ?? true
        categoryGeneral = UserDefaults.standard.object(forKey: "categoryGeneral") as? Bool ?? true
        categoryAnime = UserDefaults.standard.object(forKey: "categoryAnime") as? Bool ?? true
        categoryPeople = UserDefaults.standard.object(forKey: "categoryPeople") as? Bool ?? true
        homeCategoryGeneral = UserDefaults.standard.object(forKey: "homeCategoryGeneral") as? Bool ?? true
        homeCategoryAnime = UserDefaults.standard.object(forKey: "homeCategoryAnime") as? Bool ?? true
        homeCategoryPeople = UserDefaults.standard.object(forKey: "homeCategoryPeople") as? Bool ?? true
        orientation = Orientation(rawValue: UserDefaults.standard.string(forKey: "orientation") ?? "") ?? .portrait
        if let raw = UserDefaults.standard.string(forKey: "resolutionTier"),
           let tier = ResolutionTier(rawValue: raw) {
            resolutionTier = tier
        } else if let raw = UserDefaults.standard.string(forKey: "resolutionTiers") {
            // 1.0.9/1.0.10 多选迁移回单选：一个都没选 = 全部；
            // 多选按最低档（与多选时 atleast 下限一致）。
            let picked = raw.split(separator: ",")
                .compactMap { ResolutionTier(rawValue: String($0)) }
                .filter { $0 != .all }
            resolutionTier = picked.min(by: { $0.shortEdge < $1.shortEdge }) ?? .all
        } else {
            resolutionTier = .p1080
        }
    }

    var apiKey: String? { Keychain.load() }

    /// purity 三位图 sfw/sketchy/nsfw：无 key 永远 100；
    /// 有 key 三档独立（关 SFW 不显示 SFW）；三档全关为 "000"，列表空状态明示。
    var purity: String {
        guard hasKey else { return "100" }
        return "\(sfwEnabled ? "1" : "0")\(sketchyEnabled ? "1" : "0")\(nsfwEnabled ? "1" : "0")"
    }

    /// 探索页 categories 三位图 general/anime/people。
    var categories: String {
        "\(categoryGeneral ? "1" : "0")\(categoryAnime ? "1" : "0")\(categoryPeople ? "1" : "0")"
    }

    /// 首页 categories 三位图，与探索页独立。
    var homeCategories: String {
        "\(homeCategoryGeneral ? "1" : "0")\(homeCategoryAnime ? "1" : "0")\(homeCategoryPeople ? "1" : "0")"
    }

    /// 三档全关提示是否已弹过（设置页与分类行共用同一状态）。
    private var purityAllOffWarned = false

    /// 三档开关逻辑（Jonny 2026-12-24 定版，1.0.10 抽到 store 供
    /// 设置页与分类行共用）：关到最后一档自动跳回 SFW 并返回 true
    /// （调用方弹「至少保留一档」）；再次关闭 SFW 则真的全关。
    /// 无 key 不可调（purity 永远 100）。
    @discardableResult
    func togglePurity(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) -> Bool {
        guard hasKey else { return false }
        if !self[keyPath: keyPath] {
            self[keyPath: keyPath] = true
            purityAllOffWarned = false
            return false
        }
        let paths: [ReferenceWritableKeyPath<SettingsStore, Bool>] =
            [\.sfwEnabled, \.sketchyEnabled, \.nsfwEnabled]
        let othersOn = paths.filter { $0 != keyPath && self[keyPath: $0] }.count
        if othersOn > 0 {
            self[keyPath: keyPath] = false
            return false
        }
        if !purityAllOffWarned {
            purityAllOffWarned = true
            sfwEnabled = true
            if keyPath != \.sfwEnabled {
                self[keyPath: keyPath] = false
            }
            return true
        }
        self[keyPath: keyPath] = false
        purityAllOffWarned = false
        return false
    }

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearKey()
            return
        }
        Keychain.save(trimmed)
        hasKey = true
        AppLog.shared.log("api key saved (local keychain)")
    }

    func clearKey() {
        Keychain.delete()
        hasKey = false
        sfwEnabled = true
        sketchyEnabled = false
        nsfwEnabled = false
        AppLog.shared.log("api key cleared")
    }
}

enum Keychain {
    private static let service = "com.jonny.wallgo"
    private static let account = "wallhaven-api-key"

    static func save(_ value: String) {
        delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
