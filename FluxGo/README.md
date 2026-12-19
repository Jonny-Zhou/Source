# FluxGo

专注下载的 iOS 工具。粘贴链接、从分享菜单接收链接，或用内置浏览器打开分发站直接拦截下载，多连接加速，分块断点续传，后台也能下完。

## 功能

- 粘贴链接下载；剪贴板有链接时自动提示
- 分享菜单「FluxGo 下载」直接接收链接
- 内置浏览器：
  - 设备伪装三档（iPhone / 桌面 / Android），UA 与 JS 设备信息一起切换
  - 拦截 itms-services 安装链接，解析清单（plist）拿到真实 IPA 直链
  - 下载类链接与附件响应直接转下载引擎（带浏览器 Cookie/UA）
  - 页面嗅探：扫出页面里的安装链接与下载直链
  - 历史记录、长按链接菜单
- 下载列表：进度、速度、剩余时间；暂停 / 继续 / 取消
- 分块断点续传：暂停、杀进程、切后台都不从头再来
- 后台下载：切出应用继续下
- 文件页：分享、保存到「文件」、删除；文件同时出现在系统「文件」App 里
- 设置：最大连接数（4–32）、仅 Wi-Fi 下载、下载完成通知、浏览器默认设备模式与清除浏览数据、外观（跟随系统 / 浅色 / 深色）、清除未完成缓存、分享日志

## 引擎

内置 `DownloadEngine.swift`，正本在 Source 仓 `DownloadEngine/`（与 zContainer、SourceBox 共用同一套方案：立即开始、边下边爬坡、停滞看门狗、后台交接、单流兜底）。引擎优化按同步规则三边一起更新。

## 构建

GitHub Actions（`.github/workflows/build-fluxgo.yml`）：未签名归档 → ad-hoc 签名（应用与分享扩展均带 App Group 权限）→ 校验 → IPA 发布到 release 分支，源条目写入 `apps.json`。

- Bundle ID：`com.jonny.fluxgo`（分享扩展 `com.jonny.fluxgo.ShareExtension`，共 2 个 App ID）
- 最低系统：iOS 26.0
- 日志：应用内 `Documents/Logs/FluxGo.log`（设置页可分享）
