# DownCore

下载引擎源码。功能：多连接分段下载、断点续传、停滞重试、后台交接、单流兜底。

## 文件

- `DownloadEngine.swift`：通用实现。
- `Reference/SourceBoxDownloadEngine.swift`：参考实现。
- `Reference/VersionCompare.swift`：参考实现用到的版本比较。

## 方案

| 环节 | 做法 |
|---|---|
| 立即开始 | 第一个请求即带 `Range` 获取第一块数据，不做下载前测速等待。 |
| 连接爬坡 | worker 从 4 条起步，边下边加；快连接抢下一块，慢连接只占自己那块（work-stealing）。吞吐下降时回滚连接数。 |
| 分块断点续传 | 每块独立落盘并持久化已下字节；失败、暂停或进程重启后只请求缺失的字节范围。 |
| 停滞重试 | 一条连接长时间无字节即切断并重试该块剩余部分。 |
| 后台交接 | 进后台时，未下完的块剩余部分交给后台 `URLSession` 继续下载；回前台后前台 worker 接续。 |
| 单流兜底 | 服务器不支持 Range（回 200 而非 206）时自动单连接流式下载。 |
| 速度显示 | 滚动窗口测速，进度只报已落盘字节。 |

## 参数

- 每段独占一条 TCP 连接（HTTP/2 多路复用会把分段塌成一条连接）；通用实现 `httpMaximumConnectionsPerHost = 32`，连接上限可调（`maxConnections`，4–32，默认 16）。
- 探测用 Range GET；重定向手动走链，Range 探最终 URL；HTTP 错误立即上报。
- 通用实现：块大小 4MB；块重试 5 次；停滞 15 秒切断。
- 参考实现：每段最小 1MB，≤2MB 文件单连接；段图 3 秒 fsync 门控；停滞判定 5 秒（首字节 10 秒）；重试 5 次，退避 2/4/8/16 秒。

## 接入示例

```swift
// 下文件（可续传，进度回调在主线程）
try await DownloadEngine.shared.download(from: url, to: destination) { progress in
    // progress.bytesWritten / totalBytes / speed / fraction
}

// 下小数据
let data = try await DownloadEngine.shared.data(from: url)

// AppDelegate 后台唤醒转发（identifier 匹配才返回 true）
_ = DownloadEngine.shared.handleBackgroundEvents(
    identifier: identifier, completionHandler: completionHandler)

// 可选：日志回调
DownloadEngine.logger = { line in /* 写日志 */ }
```

接入注意：

- `sessionIdentifier` 由宿主提供。
- 任务状态在 `Documents/Downloads/DownloadEngine/<job-id>/`（job.json + 块文件），重启自动对账。
- 取消调用方 Task 会抛 `CancellationError`，块留在盘上，同 URL + 同目标再请求即续传。

## 声明

本目录为 Swift 实现；连接爬坡与分段模型参考 FluxDown（AGPL-3.0）的公开设计。
