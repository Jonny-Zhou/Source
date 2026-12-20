# DownCore（下载引擎）

zContainer（ZC）与 SourceBox（盒子）共用的下载引擎规范源码。2026-12-19 定稿，2026-12-20 入仓并改名 DownCore（原 DownloadEngine/）。

## 同步规则（最重要）

**下载优化，ZC 全局与盒子一起更新。** 任何一边的引擎改动（参数、看门狗、爬坡、后台交接、兜底逻辑），都要同步到另一边，并在本目录更新正本与本说明。不要再出现「这个优化、那个优化、方案还不一样」。

- 正本：`DownloadEngine.swift`（通用实现，ZC 2.0.0.30 全局引擎通用化）
- 参考实现：`Reference/SourceBoxDownloadEngine.swift`（SourceBox 1.0.34 真机验证版，峰值 54.8 MB/s；含镜像线路、域名学习等盒子特有能力）
- 参考依赖：`Reference/VersionCompare.swift`（盒子参考实现用到的版本比较最小集）

## 方案

一句话：**先下起来，边下边爬坡，快的顶掉慢的，永不从头再来。**

| 环节 | 做法 |
|---|---|
| 立即开始 | 第一个请求就带 `Range` 要第一块，字节在第一个响应就流动。没有测速等待（1.0.34 之前盒子要等全部线路测速完才下第一个字节，已废弃）。直连先行，镜像只在直连不可用时才竞速探测。 |
| 边下边爬坡 | worker 从 4 条起步，边下边加。快连接抢下一块、慢连接只占自己那块（work-stealing）。盒子参考实现按 2 秒吞吐反馈倍增 4→8→16→32，吞吐塌陷回滚并记 per-domain 上限（24h）；通用实现上限 16，刚停滞过的时段不扩容。 |
| 分块断点续传 | 每块独立落盘并持久化已下字节。失败、停滞、暂停、杀进程、切后台后，只请求缺失的字节范围，从停下的字节继续，绝不重下已完成部分。 |
| 停滞看门狗 | 一条连接 15 秒无字节即切断并重试该块剩余部分（ZC 2.0.0.28 核心下载修复，现全局化）。盒子另有 10 秒零字节看门狗：分段模式一个字节都不落时切单流直连并明示，单流再 15 秒明示失败。绝不坐等 0 KB/s。 |
| 后台交接 | 进后台时，未下完的块剩余部分交给后台 `URLSession`（带后台任务断言，同步交接，不走异步 Task 抢跑），挂起状态也能全速下完；回前台后前台 worker 续上后台没在搬的块。盒子 1.0.33 已真机验证此模式。 |
| 单流兜底 | 服务器不支持 Range（回 200 而非 206）时自动单连接流式下载，一样能下，只是没有多连接加速。 |
| 速度显示 | 滚动窗口测速（通用实现 2 秒窗；盒子 1 秒窗 + EMA 0.4），进度只报已落盘字节。 |

关键参数（真机验证值，改动须双边同步并记录）：

- 真实 TCP 连接数决定速度：HTTP/2 多路复用会把分段塌成一条连接，必须让每段独占一条连接（盒子用多 `URLSession` 池；通用实现 `httpMaximumConnectionsPerHost = 32`）。
- 探测用 Range GET，不信 HEAD（会撒谎）；重定向手动走链，Range 探最终 URL（GitHub Releases 签名 URL 才能正确分段），HTTP 错误立即明示，不卡 0%。
- 盒子参考实现：每段最小 1MB、≤2MB 文件单连接；段图 3 秒 fsync 门控，偏移只推进到已落盘字节；停滞判定 5 秒（首字节 10 秒）；重试 5 次退避 2/4/8/16 秒；镜像轮换只切探活通过的候选，镜像须快一倍才抢直连。
- 通用实现：块大小 4MB；块重试 5 次；停滞 15 秒切断。

## ZC 怎么用

ZC 全局只有一个引擎，所有宿主下载都走它：核心更新、IPA 链接安装、应用更新、模块更新、汉化词表、DDI、更新检查。各功能原有的下载器全部撤掉，不再单独优化。

```swift
// 下文件（可续传，进度回调在主线程）
try await DownloadEngine.shared.download(from: url, to: destination) { progress in
    // progress.bytesWritten / totalBytes / speed / fraction
}

// 下小数据（检查、词表也走引擎，吃同样的看门狗与重试）
let data = try await DownloadEngine.shared.data(from: url)

// AppDelegate 后台唤醒转发（identifier 匹配才返回 true）
_ = DownloadEngine.shared.handleBackgroundEvents(
    identifier: identifier, completionHandler: completionHandler)

// 可选：日志接宿主日志（ZC 接 ZCSS.log）
DownloadEngine.logger = { line in /* 写日志 */ }
```

接入注意：

- `sessionIdentifier` 按宿主改：ZC 保留其后台路由前缀，盒子保留 `com.jonny.sourcebox.downloads`。
- 任务状态在 `Documents/Downloads/DownloadEngine/<job-id>/`（job.json + 块文件），重启自动对账。
- 取消调用方 Task 会抛 `CancellationError`，块留在盘上，同 URL+同目标再请求即续传。
- 客体应用内部的下载（微信下文件等）是客体自己的网络，引擎管不到，也不注入客体加速。

## SourceBox 怎么用

盒子是独立应用（朋友在用），保留自己的一份引擎实现（`Reference/SourceBoxDownloadEngine.swift`，1.0.34），但方案与参数与正本一致，优化同步更新。盒子实现比通用实现多出目录下载特有能力：镜像候选线路与轮换、per-domain 连接学习、DEMS 速率均衡拆段、下载队列与安装派发状态。这些留在盒子，不进通用正本；通用正本的六项核心行为（立即开始、爬坡、续传、看门狗、后台交接、单流兜底）盒子必须保持一致。

盒子参考实现的宿主依赖（不在本目录内，属盒子本体）：`CatalogApp` / `AltVersion`（目录入队）、`IPAInspector`（链接下载后识别 IPA 身份）、`LinkDownloadParser`（本地文件导入）、安装派发（Dispatch）。抽取到其他宿主时，用通用正本的 `download(from:to:)` 入口替代目录入队即可。

## 版本记录

- 2026-12-19：方案定稿（立即开始、边下边爬坡、分块续传、停滞看门狗、后台交接、单流兜底）；ZC 全局化（2.0.0.30）与盒子同步（1.0.34）同日落地。
- 2026-12-20：规范源码入仓 Jonny-Zhou/Source `DownloadEngine/`，同步规则确立。
- 2026-12-20：改名 DownCore，目录由 `DownloadEngine/` 更名为 `DownCore/`；Swift 类型名与文件名不变，同步规则不变。
- 2026-12-20：新增宿主可调连接上限 `DownloadEngine.maxConnections`（4–32，默认 16），FluxGo 设置页使用；ZC 与盒子同步此旋钮时行为不变（默认即原上限）。

## 来源与许可

- 引擎思路学习自 zerx-lab/FluxDown（AGPL-3.0）的连接爬坡与分段模型，本目录为 Swift 自研实现。
- SourceBox 参考实现为 Jonny 自有代码（1.0.34，提交 `5c02a81`）；通用正本源自 zContainer 2.0.0.30 全局引擎。
