# FluxGo

专注下载的 iOS 工具。粘贴链接、从分享菜单接收链接，或用内置浏览器打开分发站直接拦截下载，多连接加速，分块断点续传，后台也能下完。

## 功能

- 粘贴链接下载；剪贴板有链接时自动提示
- 分享接收：在其他应用把链接分享到「FluxGo 下载」，自动识别处理——直链直接下载、平台视频链接解析下载、网页打开浏览器诱骗直链、安装链接解析真实 IPA 地址、纯文字打开搜索；一次分享多个链接或整段分享文字也能逐个识别
- 内置浏览器：
  - 设备伪装三档（iPhone / 桌面 / Android），UA 与 JS 设备信息一起切换
  - 拦截 itms-services 安装链接，解析清单（plist）拿到真实 IPA 直链
  - 下载类链接与附件响应直接转下载引擎（带浏览器 Cookie/UA）
  - 页面嗅探：扫出页面里的安装链接与下载直链
  - 历史记录、长按链接菜单
- 下载列表：总速度卡（速度图）+ 状态分组（下载中/已暂停/失败/已完成）+ 类别筛选；分段图谱进度（按引擎分块真实填充，单流回退胶囊条）+ 进度环按钮；暂停 / 继续 / 取消
- 界面：悬浮液态玻璃 Dock（下载/浏览器/文件/设置，下载角标显示进行中任务数）；强调色可选；文件页存储占用分段条
- 分块断点续传：暂停、杀进程、切后台都不从头再来
- 后台下载：切出应用继续下
- 文件页：分享、保存到「文件」、删除；文件同时出现在系统「文件」App 里
- 设置：最大连接数（4–32）、仅 Wi-Fi 下载、下载完成通知、浏览器默认设备模式与清除浏览数据、外观（跟随系统 / 浅色 / 深色）、清除未完成缓存、分享日志

## 引擎

内置 `DownloadEngine.swift`，正本在 Source 仓 `DownloadEngine/`（与 zContainer、SourceBox 共用同一套方案：立即开始、边下边爬坡、停滞看门狗、后台交接、单流兜底）。引擎优化按同步规则三边一起更新。

## 解析规则远程更新

多平台解析（抖音、快手、小红书、哔哩哔哩、微博、X、Instagram、西瓜、微视、YouTube）的可配置项抽在 `parser-rules.json`（Source 仓 `FluxGo/parser-rules.json`，raw 地址 `https://raw.githubusercontent.com/Jonny-Zhou/Source/main/FluxGo/parser-rules.json`）：

- 每个平台：`enabled` 开关、`hosts`/`hostSuffixes` 平台识别、`endpoints` 接口地址（`{code}`/`{pk}`/`{videoId}`/`{awemeId}`/`{id}` 占位符）、`headers` 请求头、`markers` 页面数据提取标记、`params` 签名与请求参数（抖音 aid/版本/WebSign 盐/A-Bogus 参数、B站 qn/fnval、X lang 等）、`cookieDomain`、`videoKeys`/`titleKeys`/`authorKeys` 数据提取键、B站 `wbiTab` 与 `qualityLabels`、YouTube `clients` 客户端阶梯；顶层 `userAgents` 管桌面/移动/抖音 UA。
- 签名算法本身（SM3、A-Bogus、WBI、X token、短码转 PK）在代码里，算法变了才需要发新 IPA；参数、接口、标记、域名变化只改规则表。
- 更新流程：改 `parser-rules.json` → `version` 加一（必须递增，同版本不生效）→ 推送 Source 仓 main → FluxGo 启动与每次解析前自动拉取（10 分钟节流，设置页「更新解析规则」可手动强制），校验通过后缓存到 `Documents/parser-rules.json`；拉取失败或校验不过用缓存/内置规则兜底。设置页「解析规则」显示当前生效版本，日志 `parser rules updated: vN` 记录更新。
- 停用某平台：把该平台 `enabled` 改 `false` 并递增版本，解析会明确提示已暂停。

## 构建

GitHub Actions（`.github/workflows/build-fluxgo.yml`）：未签名归档 → ad-hoc 签名（应用与分享扩展均带 App Group 权限）→ 校验 → IPA 发布到 release 分支，源条目写入 `apps.json`。

- Bundle ID：`com.jonny.fluxgo`（分享扩展 `com.jonny.fluxgo.ShareExtension`，共 2 个 App ID）
- 最低系统：iOS 17.0（iOS 26 上液态玻璃胶囊，iOS 17–25 用材质胶囊兜底）
- 日志：应用内 `Documents/Logs/FluxGo.log`（设置页可分享）
