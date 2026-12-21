import Foundation

// MARK: - Parser rules (remote-updatable, 1.4.9)
//
// Multi-platform parse rules live in a JSON table so a
// platform changing its API, signing params or page
// markers needs only a rules edit, not a new IPA.
// Source of truth: Source repo FluxGo/parser-rules.json
// (raw). FluxGo refreshes on launch and before each
// parse (throttled), caches to Documents, and falls
// back to the built-in copy below when offline or when
// the remote file fails validation. Signing algorithms
// (SM3/A-Bogus/WBI/xToken) stay in code; their tunable
// parameters (salts, aid, versions, WBI table, client
// ladder) come from the rules.

struct ParserRules: Codable {
    var version: Int
    var updatedAt: String?
    var minAppVersion: String?
    var note: String?
    var userAgents: [String: String]?
    var platforms: [String: PlatformRule]
}

struct PlatformRule: Codable {
    var enabled: Bool?
    var hosts: [String]?
    var hostSuffixes: [String]?
    var endpoints: [String: String]?
    var headers: [String: String]?
    var markers: [String]?
    var params: [String: String]?
    var cookieDomain: String?
    var videoKeys: [String]?
    var titleKeys: [String]?
    var authorKeys: [String]?
    var idQueryNames: [String]?
    var idPathMarkers: [String]?
    var pathMarkers: [String]?
    var wbiTab: [Int]?
    var qualityLabels: [String: String]?
    var clients: [YouTubeClientRule]?
}

struct YouTubeClientRule: Codable {
    var name: String
    var version: String
    var ua: String
    var extra: [String: String]?
}

/// Thread-safe rules holder. `current` is the cached
/// remote rules when valid, otherwise the built-in set.
final class ParserRulesStore: @unchecked Sendable {
    static let shared = ParserRulesStore()

    static let remoteURL = URL(string: "https://raw.githubusercontent.com/Jonny-Zhou/Source/main/FluxGo/parser-rules.json")!
    static let builtinVersion = 6

    private let lock = NSLock()
    private var rules: ParserRules
    private var lastRefresh = Date.distantPast
    private var refreshing = false

    private var cacheFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appending(path: "parser-rules.json", directoryHint: .notDirectory)
    }

    private init() {
        let builtin = Self.decode(Data(Self.builtinJSON.utf8))!
        rules = builtin
        if let data = try? Data(contentsOf: cacheFile),
           let cached = Self.decode(data), cached.version >= builtin.version {
            rules = cached
        }
    }

    var current: ParserRules {
        lock.lock(); defer { lock.unlock() }
        return rules
    }

    var version: Int { current.version }

    private static func decode(_ data: Data) -> ParserRules? {
        guard let decoded = try? JSONDecoder().decode(ParserRules.self, from: data),
              decoded.version > 0, !decoded.platforms.isEmpty else { return nil }
        return decoded
    }

    /// Fetches the remote rules when the last successful
    /// check is older than `minInterval`. Failures keep
    /// the current (cached or built-in) rules.
    func refreshIfNeeded(minInterval: TimeInterval = 600, force: Bool = false) async {
        lock.lock()
        let stale = Date().timeIntervalSince(lastRefresh) > minInterval
        if refreshing || (!force && !stale) { lock.unlock(); return }
        refreshing = true
        lock.unlock()
        defer {
            lock.lock(); refreshing = false; lock.unlock()
        }
        var req = URLRequest(url: Self.remoteURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 8
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let remote = Self.decode(data) else {
                FluxLog.write("parser rules refresh: invalid response, keep v\(version)")
                return
            }
            lock.lock()
            lastRefresh = Date()
            if remote.version > rules.version {
                rules = remote
                try? data.write(to: cacheFile, options: .atomic)
                FluxLog.write("parser rules updated: v\(remote.version)")
            } else {
                FluxLog.write("parser rules current: v\(rules.version) (remote v\(remote.version))")
            }
            lock.unlock()
        } catch {
            FluxLog.write("parser rules refresh failed: \(error.localizedDescription), keep v\(version)")
        }
    }

    // MARK: Accessors (rule value wins, fallback otherwise)

    func rule(for platform: String) -> PlatformRule? { current.platforms[platform] }

    func isEnabled(_ platform: String) -> Bool { rule(for: platform)?.enabled ?? true }

    func userAgent(_ key: String, fallback: String) -> String {
        current.userAgents?[key] ?? fallback
    }

    func endpoint(_ platform: String, _ key: String, fallback: String) -> String {
        rule(for: platform)?.endpoints?[key] ?? fallback
    }

    func endpointURL(_ platform: String, _ key: String, fallback: String, replacing pairs: [String: String] = [:]) -> URL {
        var text = endpoint(platform, key, fallback: fallback)
        for (k, v) in pairs { text = text.replacingOccurrences(of: "{\(k)}", with: v) }
        if let url = URL(string: text) { return url }
        // A malformed remote template must never crash
        // parsing: fall back to the built-in endpoint
        // with placeholders percent-encoded.
        let cleaned = fallback.replacingOccurrences(of: "{", with: "%7B")
            .replacingOccurrences(of: "}", with: "%7D")
        return URL(string: cleaned) ?? URL(string: "https://example.com")!
    }

    func param(_ platform: String, _ key: String, fallback: String) -> String {
        rule(for: platform)?.params?[key] ?? fallback
    }

    func headers(_ platform: String, fallback: [String: String] = [:]) -> [String: String] {
        var out = fallback
        for (k, v) in rule(for: platform)?.headers ?? [:] { out[k] = v }
        return out
    }

    func markers(_ platform: String, fallback: [String]) -> [String] {
        let m = rule(for: platform)?.markers
        return (m?.isEmpty == false) ? m! : fallback
    }

    func hosts(_ platform: String) -> [String]? {
        let h = rule(for: platform)?.hosts
        return (h?.isEmpty == false) ? h : nil
    }

    func cookieDomain(_ platform: String, fallback: String) -> String {
        rule(for: platform)?.cookieDomain ?? fallback
    }

    static let builtinJSON = #"""
{
  "minAppVersion": "1.4.9",
  "note": "FluxGo 多平台解析规则表。平台改接口/签名参数/页面标记时只改本文件并递增 version，FluxGo 启动与解析前自动拉取；拉取失败用内置规则兜底。字段说明见 FluxGo/README.md「解析规则远程更新」。",
  "platforms": {
    "bilibili": {
      "cookieDomain": "bilibili.com",
      "enabled": true,
      "endpoints": {
        "arcSearch": "https://api.bilibili.com/x/space/wbi/arc/search",
        "card": "https://api.bilibili.com/x/web-interface/card",
        "nav": "https://api.bilibili.com/x/web-interface/nav",
        "playurl": "https://api.bilibili.com/x/player/wbi/playurl",
        "spi": "https://api.bilibili.com/x/frontend/finger/spi",
        "view": "https://api.bilibili.com/x/web-interface/view"
      },
      "headers": {
        "Referer": "https://www.bilibili.com/"
      },
      "hosts": [
        "b23.tv",
        "www.bilibili.com",
        "bilibili.com",
        "m.bilibili.com",
        "space.bilibili.com"
      ],
      "params": {
        "fnval": "4048",
        "fnver": "0",
        "fourk": "1",
        "qn": "127"
      },
      "qualityLabels": {
        "112": "1080P+",
        "116": "1080P60",
        "120": "4K",
        "125": "HDR",
        "126": "杜比视界",
        "127": "8K",
        "16": "360P",
        "32": "480P",
        "64": "720P",
        "80": "1080P"
      },
      "wbiTab": [
        46,
        47,
        18,
        2,
        53,
        8,
        23,
        32,
        15,
        50,
        10,
        31,
        58,
        3,
        45,
        35,
        27,
        43,
        5,
        49,
        33,
        9,
        42,
        19,
        29,
        28,
        14,
        39,
        12,
        38,
        41,
        13,
        37,
        48,
        7,
        16,
        24,
        55,
        40,
        61,
        26,
        17,
        0,
        1,
        60,
        51,
        30,
        4,
        22,
        25,
        54,
        21,
        56,
        59,
        6,
        63,
        57,
        62,
        11,
        36,
        20,
        34,
        44,
        52
      ]
    },
    "douyin": {
      "enabled": true,
      "endpoints": {
        "detail": "https://www.douyin.com/aweme/v1/web/aweme/detail/",
        "home": "https://www.douyin.com/",
        "videoPage": "https://www.douyin.com/video/{awemeId}"
      },
      "headers": {
        "Referer": "https://www.douyin.com/"
      },
      "hostSuffixes": [
        ".douyin.com",
        ".iesdouyin.com"
      ],
      "hosts": [
        "v.douyin.com",
        "douyin.com",
        "www.douyin.com",
        "iesdouyin.com",
        "www.iesdouyin.com"
      ],
      "idPathMarkers": [
        "video",
        "note"
      ],
      "idQueryNames": [
        "modal_id",
        "aweme_id",
        "item_id"
      ],
      "params": {
        "abogusAid": "6383",
        "abogusPageId": "6241",
        "abogusSalt": "dhzx",
        "aid": "6383",
        "browserInfo": "1920|947|1920|1032|1920|1032|1920|1080|Win32",
        "browser_language": "zh-CN",
        "browser_name": "Chrome",
        "browser_online": "true",
        "browser_platform": "Win32",
        "browser_version": "130.0.0.0",
        "channel": "channel_pc_web",
        "cookie_enabled": "true",
        "cpu_core_num": "12",
        "device_memory": "8",
        "device_platform": "webapp",
        "downlink": "10",
        "effective_type": "4g",
        "engine_name": "Blink",
        "engine_version": "130.0.0.0",
        "os_name": "Windows",
        "os_version": "10",
        "pc_client_type": "1",
        "platform": "PC",
        "round_trip_time": "0",
        "screen_height": "1080",
        "screen_width": "1920",
        "update_version_code": "170400",
        "version_code": "290100",
        "version_name": "29.1.0",
        "websignSalt": "A96D855A08C0A9707F8BEF0D9A527E4E"
      }
    },
    "instagram": {
      "cookieDomain": "instagram.com",
      "enabled": true,
      "endpoints": {
        "api": "https://i.instagram.com/api/v1/media/{pk}/info/",
        "embed": "https://www.instagram.com/p/{code}/embed/captioned/",
        "post": "https://www.instagram.com/p/{code}/"
      },
      "headers": {
        "Origin": "https://www.instagram.com",
        "Referer": "https://www.instagram.com/",
        "X-ASBD-ID": "198387",
        "X-IG-App-ID": "936619743392459",
        "X-Requested-With": "XMLHttpRequest"
      },
      "hosts": [
        "instagram.com",
        "www.instagram.com"
      ],
      "markers": [
        "\"contextJSON\":",
        "contextJSON"
      ],
      "params": {
        "crawlerUA": "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
      },
      "pathMarkers": [
        "p",
        "reel",
        "reels",
        "tv"
      ]
    },
    "kuaishou": {
      "authorKeys": [
        "userName",
        "name",
        "nickName"
      ],
      "enabled": true,
      "headers": {
        "Referer": "https://www.kuaishou.com/"
      },
      "hosts": [
        "v.kuaishou.com",
        "www.kuaishou.com",
        "kuaishou.com",
        "m.gifshow.com",
        "www.gifshow.com"
      ],
      "markers": [
        "window.__APOLLO_STATE__=",
        "window.__APOLLO_STATE__ =",
        "window.__INITIAL_STATE__=",
        "window.__INITIAL_STATE__ ="
      ],
      "titleKeys": [
        "caption",
        "title"
      ],
      "videoKeys": [
        "photoUrl",
        "mainUrl",
        "videoUrl",
        "playUrl"
      ]
    },
    "tiktok": {
      "cookieDomain": "tiktok.com",
      "enabled": true,
      "endpoints": {
        "awemeFeed": "https://api16-normal-c-useast1a.tiktokv.com/aweme/v1/feed/?aweme_id={id}&aid={aid}&version_code=290100&device_platform=web",
        "photoPage": "https://www.tiktok.com/photo/{id}",
        "videoPage": "https://www.tiktok.com/video/{id}"
      },
      "headers": {
        "Referer": "https://www.tiktok.com/"
      },
      "hosts": [
        "tiktok.com",
        "www.tiktok.com",
        "m.tiktok.com",
        "vm.tiktok.com",
        "vt.tiktok.com"
      ],
      "markers": [
        "__UNIVERSAL_DATA_FOR_REHYDRATION__",
        "SIGI_STATE"
      ],
      "params": {
        "aid": "1988"
      }
    },
    "twitter": {
      "enabled": true,
      "endpoints": {
        "graphqlBase": "https://x.com/i/api/graphql",
        "guestActivate": "https://api.twitter.com/1.1/guest/activate.json",
        "syndication": "https://cdn.syndication.twimg.com/tweet-result"
      },
      "hosts": [
        "x.com",
        "www.x.com",
        "twitter.com",
        "www.twitter.com",
        "mobile.twitter.com",
        "t.co"
      ],
      "params": {
        "bearer": "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA",
        "lang": "en",
        "tweetDetailQueryId": "dQDdKtt882nl-Km98FJGSQ",
        "userByScreenNameQueryId": "IGgvgiOx4QZndDHuD3x9TQ",
        "userTweetsQueryId": "E3opETHurmVJflFsUBVuUQ"
      }
    },
    "wechatChannels": {
      "authorKeys": [
        "nickname",
        "nickName",
        "author"
      ],
      "cookieDomain": "tencent.com",
      "enabled": true,
      "endpoints": {
        "feedInfo": "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info?_rid={rid}&_pageUrl=https%3A%2F%2Fchannels.weixin.qq.com%2Ffinder-preview%2Fpages%2Ffeed",
        "login": "https://yuanbao.tencent.com/",
        "parseResult": "https://yuanbao.tencent.com/api/weixin/get_parse_result",
        "shareURL": "https://weixin.qq.com/sph/{id}"
      },
      "headers": {
        "Origin": "https://yuanbao.tencent.com",
        "Referer": "https://yuanbao.tencent.com/chat/naQivTmsDa/",
        "x-language": "zh-CN",
        "x-platform": "mac",
        "x-source": "web",
        "x-webversion": "2.69.0"
      },
      "hosts": [
        "channels.weixin.qq.com"
      ],
      "params": {
        "decodeKeyNames": "decodeKey,decode_key,encKey",
        "downloadReferer": "https://channels.weixin.qq.com/",
        "feedReferer": "https://channels.weixin.qq.com/finder-preview/pages/feed?entry_card_type=48&comment_scene=39&appid=0&token={token}&entry_scene=0&eid={eid}",
        "parseScene": "1",
        "parseType": "video_channel_url"
      },
      "titleKeys": [
        "description",
        "title",
        "desc"
      ],
      "videoKeys": [
        "videoUrl",
        "originVideoUrl"
      ]
    },
    "weibo": {
      "cookieDomain": "weibo.com",
      "enabled": true,
      "endpoints": {
        "mshow": "https://m.weibo.cn/api/statuses/show",
        "show": "https://weibo.com/ajax/statuses/show",
        "tv": "https://weibo.com/tv/api/component"
      },
      "headers": {
        "Origin": "https://weibo.com",
        "Referer": "https://weibo.com/"
      },
      "hosts": [
        "weibo.com",
        "www.weibo.com",
        "m.weibo.cn",
        "video.weibo.com",
        "h5.video.weibo.com",
        "t.cn"
      ],
      "params": {
        "tvReferer": "https://weibo.com/tv/home"
      },
      "videoKeys": [
        "mp4_720p_mp4",
        "mp4_hd_url",
        "stream_url_hd",
        "mp4_sd_url",
        "stream_url"
      ]
    },
    "weishi": {
      "enabled": true,
      "headers": {
        "Referer": "https://h5.weishi.qq.com/"
      },
      "hosts": [
        "h5.weishi.qq.com",
        "video.weishi.qq.com",
        "m.weishi.qq.com",
        "isee.weishi.qq.com",
        "weishi.qq.com"
      ],
      "markers": [
        "window.Vise.initState"
      ]
    },
    "xiaohongshu": {
      "cookieDomain": "xiaohongshu.com",
      "enabled": true,
      "headers": {
        "Referer": "https://www.xiaohongshu.com/"
      },
      "hosts": [
        "xhslink.cn",
        "xhslink.com",
        "www.xiaohongshu.com",
        "xiaohongshu.com"
      ],
      "markers": [
        "window.__INITIAL_STATE__="
      ]
    },
    "xigua": {
      "enabled": true,
      "endpoints": {
        "article": "https://m.toutiao.com/article/{id}/",
        "vod": "https://vod.bytedanceapi.com/"
      },
      "headers": {
        "Referer": "https://www.ixigua.com/"
      },
      "hosts": [
        "www.ixigua.com",
        "ixigua.com",
        "m.ixigua.com",
        "v.ixigua.com"
      ],
      "markers": [
        "id=\"RENDER_DATA\""
      ]
    },
    "youtube": {
      "clients": [
        {
          "extra": {
            "deviceMake": "Apple",
            "deviceModel": "iPhone16,2",
            "osName": "iOS",
            "osVersion": "17.5.1.21F90"
          },
          "name": "IOS",
          "ua": "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 17_5 like Mac OS X)",
          "version": "20.10.4"
        },
        {
          "extra": {
            "deviceMake": "Oculus",
            "deviceModel": "Quest 3",
            "osName": "Android",
            "osVersion": "12L"
          },
          "name": "ANDROID_VR",
          "ua": "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
          "version": "1.65.10"
        },
        {
          "extra": {
            "deviceMake": "Apple",
            "deviceModel": "RealityDevice17,1",
            "osName": "visionOS",
            "osVersion": "1.0.0.22N301"
          },
          "name": "VISIONOS",
          "ua": "com.google.VisionPro/1.02 (Vision Pro; U; CPU OS 1_0 like Mac OS X)",
          "version": "1.02"
        },
        {
          "extra": {},
          "name": "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
          "ua": "",
          "version": "2.0"
        }
      ],
      "enabled": true,
      "endpoints": {
        "player": "https://www.youtube.com/youtubei/v1/player?prettyPrint=false",
        "watch": "https://www.youtube.com/watch?v={videoId}"
      },
      "hosts": [
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "youtu.be",
        "music.youtube.com"
      ]
    }
  },
  "updatedAt": "2026-12-21T16:47:00+08:00",
  "userAgents": {
    "desktop": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
    "douyin": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
    "mobile": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
  },
  "version": 7
}
"""#
}
