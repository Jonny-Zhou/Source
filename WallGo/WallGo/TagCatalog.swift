// WallGo（壁纸走起）— 热门标签与中英标签对照（Jonny 2026-12-24 定版）：
// 显示中文、实际搜索走官网英文标签；搜索框输入中文自动转英文再搜，
// 表里没有的中文不硬发 API，提示并给相近建议。
// 热门标签英文名 2026-12-24 逐个实测 Wallhaven 搜索有量（nature 7.4万、
// anime girls 13.8万、cyberpunk 6188 等），不是编的。
import Foundation

struct TagEntry: Identifiable {
    let zh: String
    let en: String
    var id: String { en }
}

enum TagCatalog {
    /// 分类页搜索框聚焦时显示的热门标签（中文显示 / 英文搜索）。
    static let hotTags: [TagEntry] = [
        .init(zh: "风景", en: "nature"),
        .init(zh: "动漫", en: "anime"),
        .init(zh: "动漫少女", en: "anime girls"),
        .init(zh: "赛博朋克", en: "cyberpunk"),
        .init(zh: "像素艺术", en: "pixel art"),
        .init(zh: "太空", en: "space"),
        .init(zh: "山脉", en: "mountains"),
        .init(zh: "海洋", en: "ocean"),
        .init(zh: "城市", en: "city"),
        .init(zh: "森林", en: "forest"),
        .init(zh: "日落", en: "sunset"),
        .init(zh: "天空", en: "sky"),
        .init(zh: "夜晚", en: "night"),
        .init(zh: "星空", en: "stars"),
        .init(zh: "极简", en: "minimalism"),
        .init(zh: "抽象", en: "abstract"),
        .init(zh: "奇幻", en: "fantasy"),
        .init(zh: "科幻", en: "science fiction"),
        .init(zh: "猫", en: "cat"),
        .init(zh: "汽车", en: "car"),
        .init(zh: "樱花", en: "cherry blossom"),
        .init(zh: "龙", en: "dragon"),
        .init(zh: "霓虹", en: "neon"),
        .init(zh: "人像", en: "portrait"),
        // 1.0.2 扩充（Jonny 2026-12-24：照官网热门再取一批，共 52 个；
        // 英文名逐个实测有量，如 digital art/video games/woman/girl/dark 均数千+）
        .init(zh: "数字艺术", en: "digital art"),
        .init(zh: "电子游戏", en: "video games"),
        .init(zh: "插画", en: "illustration"),
        .init(zh: "风光", en: "landscape"),
        .init(zh: "云彩", en: "clouds"),
        .init(zh: "树木", en: "trees"),
        .init(zh: "花朵", en: "flowers"),
        .init(zh: "鸟类", en: "birds"),
        .init(zh: "建筑", en: "architecture"),
        .init(zh: "街道", en: "street"),
        .init(zh: "黑暗", en: "dark"),
        .init(zh: "女性", en: "woman"),
        .init(zh: "女孩", en: "girl"),
        .init(zh: "月亮", en: "moon"),
        .init(zh: "雪景", en: "snow"),
        .init(zh: "湖泊", en: "lake"),
        .init(zh: "雨天", en: "rain"),
        .init(zh: "星球", en: "planet"),
        .init(zh: "海滩", en: "beach"),
        .init(zh: "城堡", en: "castle"),
        .init(zh: "天使", en: "angel"),
        .init(zh: "恶魔", en: "demon"),
        .init(zh: "狐狸", en: "fox"),
        .init(zh: "沙漠", en: "desert"),
        .init(zh: "彩虹", en: "rainbow"),
        .init(zh: "火焰", en: "fire"),
        .init(zh: "渐变", en: "gradient"),
        .init(zh: "纹身", en: "tattoo"),
        // 1.0.3 扩充（Jonny 2026-12-24：探索页填满，共 113 个；
        // 英文名逐个实测 Wallhaven 搜索有量，如 black background 2.1万、blue 7.1万）
        .init(zh: "黑色背景", en: "black background"),
        .init(zh: "深色背景", en: "dark background"),
        .init(zh: "白色背景", en: "white background"),
        .init(zh: "复古", en: "retro"),
        .init(zh: "蒸汽波", en: "vaporwave"),
        .init(zh: "雨天", en: "rain"),
        .init(zh: "银河", en: "galaxy"),
        .init(zh: "星云", en: "nebula"),
        .init(zh: "极光", en: "aurora"),
        .init(zh: "瀑布", en: "waterfall"),
        .init(zh: "河流", en: "river"),
        .init(zh: "岛屿", en: "island"),
        .init(zh: "秋叶", en: "autumn leaves"),
        .init(zh: "日本", en: "japan"),
        .init(zh: "东京", en: "tokyo"),
        .init(zh: "桥梁", en: "bridge"),
        .init(zh: "公路", en: "road"),
        .init(zh: "灯塔", en: "lighthouse"),
        .init(zh: "咖啡", en: "coffee"),
        .init(zh: "书籍", en: "books"),
        .init(zh: "狗", en: "dog"),
        .init(zh: "狼", en: "wolf"),
        .init(zh: "猫头鹰", en: "owl"),
        .init(zh: "熊", en: "bear"),
        .init(zh: "鹿", en: "deer"),
        .init(zh: "马", en: "horse"),
        .init(zh: "蝴蝶", en: "butterfly"),
        .init(zh: "向日葵", en: "sunflower"),
        .init(zh: "宇航员", en: "astronaut"),
        .init(zh: "机器人", en: "robot"),
        .init(zh: "机甲", en: "mecha"),
        .init(zh: "未来感", en: "futuristic"),
        .init(zh: "蒸汽朋克", en: "steampunk"),
        .init(zh: "哥特", en: "gothic"),
        .init(zh: "女巫", en: "witch"),
        .init(zh: "武士", en: "samurai"),
        .init(zh: "骑士", en: "knight"),
        .init(zh: "剑", en: "sword"),
        .init(zh: "铠甲", en: "armor"),
        .init(zh: "魔法", en: "magic"),
        .init(zh: "水下", en: "underwater"),
        .init(zh: "烟花", en: "fireworks"),
        .init(zh: "圣诞", en: "christmas"),
        .init(zh: "万圣节", en: "halloween"),
        .init(zh: "油画", en: "oil painting"),
        .init(zh: "水彩", en: "watercolor"),
        .init(zh: "黑白", en: "black and white"),
        .init(zh: "红色", en: "red"),
        .init(zh: "蓝色", en: "blue"),
        .init(zh: "紫色", en: "purple"),
        .init(zh: "粉色", en: "pink"),
        .init(zh: "绿色", en: "green"),
        .init(zh: "城市夜景", en: "city night"),
        .init(zh: "耳机", en: "headphones"),
        .init(zh: "吉他", en: "guitar"),
        .init(zh: "音乐", en: "music"),
        .init(zh: "摩托车", en: "motorcycle"),
        .init(zh: "飞机", en: "airplane"),
        .init(zh: "火车", en: "train"),
        .init(zh: "轮船", en: "ship"),
        .init(zh: "热气球", en: "hot air balloon"),
    ]

    /// 中英对照表：中文输入 → 官网英文标签。覆盖热门+常用。
    static let zhToEn: [String: String] = [
        "风景": "nature", "自然": "nature", "风光": "landscape",
        "动漫": "anime", "动画": "anime", "二次元": "anime",
        "动漫少女": "anime girls", "动漫女孩": "anime girls",
        "赛博朋克": "cyberpunk", "像素艺术": "pixel art", "像素": "pixel art",
        "太空": "space", "宇宙": "space", "星球": "planet",
        "山": "mountains", "山脉": "mountains", "雪山": "mountains",
        "海洋": "ocean", "大海": "ocean", "海": "ocean", "海边": "beach",
        "海滩": "beach", "沙滩": "beach", "岛屿": "island", "岛": "island",
        "城市": "city", "都市": "city", "建筑": "architecture",
        "森林": "forest", "树": "trees", "树木": "trees",
        "日落": "sunset", "夕阳": "sunset", "日出": "sunrise",
        "天空": "sky", "云": "clouds", "云彩": "clouds", "云朵": "clouds",
        "夜晚": "night", "夜景": "night", "星空": "stars", "星星": "stars",
        "月亮": "moon", "月球": "moon", "太阳": "sun",
        "极简": "minimalism", "简约": "minimalism", "抽象": "abstract",
        "奇幻": "fantasy", "魔幻": "fantasy", "科幻": "science fiction",
        "猫": "cat", "猫咪": "cat", "狗": "dog", "狗狗": "dog",
        "动物": "animals", "鸟": "birds", "狼": "wolf", "狐狸": "fox",
        "龙": "dragon", "机器人": "robot", "机甲": "robot",
        "汽车": "car", "跑车": "car", "摩托车": "motorcycle",
        "火车": "train", "飞机": "airplane", "公路": "road", "桥梁": "bridge",
        "樱花": "cherry blossom", "花": "flowers", "花朵": "flowers",
        "霓虹": "neon", "黑暗": "dark", "黑色": "dark",
        "人像": "portrait", "人物": "people", "女性": "woman",
        "女孩": "girl", "女生": "girl", "男性": "man", "男孩": "boy",
        "时尚": "fashion", "纹身": "tattoo", "骷髅": "skull",
        "冬天": "winter", "雪": "snow", "雪景": "snow",
        "秋天": "autumn", "秋": "autumn", "春天": "spring", "夏天": "summer",
        "雨": "rain", "雨天": "rain", "湖": "lake", "湖泊": "lake",
        "河流": "river", "瀑布": "waterfall", "沙漠": "desert",
        "游戏": "gaming", "科技": "technology", "蒸汽波": "vaporwave",
        "美食": "food", "咖啡": "coffee", "音乐": "music",
        "运动": "sports", "足球": "football", "篮球": "basketball",
        "红色": "red", "蓝色": "blue", "绿色": "green", "紫色": "purple",
        "粉色": "pink", "白色": "white", "金色": "gold",
        "太空船": "spaceship", "飞船": "spaceship", "银河": "galaxy",
        "地球": "earth", "火": "fire", "火焰": "fire", "水": "water",
        "冰": "ice", "闪电": "lightning", "彩虹": "rainbow",
        "城堡": "castle", "寺庙": "temple", "街道": "street",
        "房间": "room", "窗户": "window", "书": "book",
        "剑": "sword", "武器": "weapon", "铠甲": "armor",
        "天使": "angel", "恶魔": "demon", "魔法": "magic",
        "森林小屋": "cabin", "小屋": "cabin", "灯塔": "lighthouse",
        "数字艺术": "digital art", "电子游戏": "video games",
        "插画": "illustration", "鸟类": "birds", "渐变": "gradient",
        "女巫": "witch", "骷髅头": "skull", "极光": "aurora",
        "银河系": "galaxy", "宇航员": "astronaut", "武士": "samurai",
        "吸血鬼": "vampire", "机甲少女": "mecha", "复古": "retro",
        "图案": "pattern", "海浪": "waves", "树叶": "leaves",
        "玫瑰": "rose", "水下": "underwater",
        "黑色背景": "black background", "深色背景": "dark background", "白色背景": "white background", "复古": "retro",
        "蒸汽波": "vaporwave", "雨天": "rain", "银河": "galaxy", "星云": "nebula",
        "极光": "aurora", "瀑布": "waterfall", "河流": "river", "岛屿": "island",
        "秋叶": "autumn leaves", "日本": "japan", "东京": "tokyo", "桥梁": "bridge",
        "公路": "road", "灯塔": "lighthouse", "咖啡": "coffee", "书籍": "books",
        "狗": "dog", "狼": "wolf", "猫头鹰": "owl", "熊": "bear",
        "鹿": "deer", "马": "horse", "蝴蝶": "butterfly", "向日葵": "sunflower",
        "宇航员": "astronaut", "机器人": "robot", "机甲": "mecha", "未来感": "futuristic",
        "蒸汽朋克": "steampunk", "哥特": "gothic", "女巫": "witch", "武士": "samurai",
        "骑士": "knight", "剑": "sword", "铠甲": "armor", "魔法": "magic",
        "水下": "underwater", "烟花": "fireworks", "圣诞": "christmas", "万圣节": "halloween",
        "油画": "oil painting", "水彩": "watercolor", "黑白": "black and white", "红色": "red",
        "蓝色": "blue", "紫色": "purple", "粉色": "pink", "绿色": "green",
        "城市夜景": "city night", "耳机": "headphones", "吉他": "guitar", "音乐": "music",
        "摩托车": "motorcycle", "飞机": "airplane", "火车": "train", "轮船": "ship",
        "热气球": "hot air balloon",
    ]

    struct Conversion {
        var query: String                 // 转好的英文查询（可直接发 API）
        var converted: [(zh: String, en: String)] = []
        var unknown: [String] = []        // 表里没有的中文词
        var suggestions: [TagEntry] = []  // 相近建议
        var hasChinese: Bool { !converted.isEmpty || !unknown.isEmpty }
    }

    /// 搜索框输入转换：英文原样走；中文逐词转英文，保留 +/-/@ 语法。
    static func convert(_ input: String) -> Conversion {
        var result = Conversion(query: "")
        var outTokens: [String] = []
        for rawToken in input.split(whereSeparator: { $0.isWhitespace }) {
            var token = String(rawToken)
            var prefix = ""
            if token.hasPrefix("+") || token.hasPrefix("-") {
                prefix = String(token.removeFirst())
            }
            if token.hasPrefix("@") || !containsCJK(token) {
                outTokens.append(prefix + token)
                continue
            }
            // 中文词：先整词查表，再贪心最长子串替换
            if let en = zhToEn[token] {
                outTokens.append(prefix + en)
                result.converted.append((token, en))
                continue
            }
            var rest = token
            var pieces: [String] = []
            var ok = true
            while !rest.isEmpty {
                if let hit = longestMatch(in: rest) {
                    pieces.append(hit.en)
                    result.converted.append((hit.zh, hit.en))
                    rest = String(rest.dropFirst(hit.zh.count))
                } else {
                    ok = false
                    break
                }
            }
            if ok {
                outTokens.append(prefix + pieces.joined(separator: " "))
            } else {
                result.unknown.append(token)
            }
        }
        result.query = outTokens.joined(separator: " ")
        if !result.unknown.isEmpty {
            result.suggestions = suggestions(for: result.unknown)
        }
        return result
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func longestMatch(in s: String) -> (zh: String, en: String)? {
        var best: (zh: String, en: String)?
        for (zh, en) in zhToEn where s.hasPrefix(zh) {
            if best == nil || zh.count > best!.zh.count { best = (zh, en) }
        }
        return best
    }

    /// 未知中文的相近建议：含相同字的对照词 + 热门标签兜底。
    private static func suggestions(for unknown: [String]) -> [TagEntry] {
        var seen = Set<String>()
        var out: [TagEntry] = []
        for word in unknown {
            for (zh, en) in zhToEn where zh != word && !seen.contains(en)
                && word.contains(where: { zh.contains($0) }) {
                seen.insert(en)
                out.append(TagEntry(zh: zh, en: en))
                if out.count >= 6 { return out }
            }
        }
        for tag in hotTags where !seen.contains(tag.en) {
            out.append(tag)
            if out.count >= 6 { break }
        }
        return out
    }
}
