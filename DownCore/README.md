# DownCore

DownCore 是 zContainer 的安卓转译核心：只取 Husk 的 translation core，让 APK 在 ZC 窗口里经转译运行。Husk 的桌面、商店、QEMU 模拟层和 PS4 层不进入 DownCore。

**形态：源码组件，不是模块。** 核心以最小客体包由 ZC 下载安装、宿主内置管理，不走模块挂载，不出现在模块列表。

**命名：** 对外名 DownCore（2026-12-20 起，旧名 ZC Droid）。包标识 `com.jonny.zcdroid` 与内部标识不变，保更新链；ZC 侧的 ZCD 壳名另议。

## 形态

- 核心以最小客体包形态存在，像一张身份证：ZC 靠它识别窗口、启动核心进程；它不上桌面、不占桌面位置（设置→App 里可见，桌面隐藏）。
- APK 的安装、更新、卸载走 ZC 原有路线，和 IPA 一样；DownCore 只负责转译运行，不接管 APK 管理。
- ZC 设置中提供安卓核心开关。装 APK 时若未安装核心，ZC 提示安装；卸载核心后不再提示核心更新，再启用时下载最新核心。
- 一次运行一个 APK，关核心窗口切换。

## 目录

- `core/`：核心包发布区与更新清单。ZC 读取 `core/version.json` 检查核心版本；`core/releases/` 是发布索引。
- `source/`：核心源码增量（相对 Husk 上游钉住提交的全部改动）与构成说明，见 `source/UPSTREAM.md`。
- `patches/`：框架缺口与兼容优化补丁。每个补丁保留根源、影响面和测试方法。
- `NOTICE.md`：上游署名与许可说明。
- `LICENSE-HUSK-GPL-2.0.txt`：Husk 上游 GPL-2.0 许可文本。

## 版本规则

- 核心使用独立版本号，不跟随 ZC 本体版本。首个可发布核心从 `1.0.0` 起。
- 兼容补丁和框架优化按轮次递增：小修复递增 patch，新增能力或较大兼容面变化递增 minor。
- `core/version.json` 的 `latest` 指向当前最新核心。

## 更新通道

- 清单地址：`https://raw.githubusercontent.com/Jonny-Zhou/Source/main/DownCore/core/version.json`
- 核心更新走整包覆盖：ZC 拉取新版核心包后经自己的安装管线覆盖安装，保留 ZC 侧的 APK 数据。
- 核心包二进制放本仓 GitHub Releases（`downcore-<version>` tag，资产 `DownCore-<version>.ipa`），`core/releases/` 只放发布索引与说明，避免把大文件塞进 git 历史。旧路径 `ZCDroid/core/version.json` 保留同内容清单供旧版 ZC 读取，新版 ZC 切换到 DownCore 清单地址后退役。
- 发布顺序：Husk 仓构建并出 `zcdroid-<version>` 构建发布（构建记录）→ 本仓 `core/publish-request.json` 加入该版本触发 DownCore 发布工作流（镜像到本仓 `downcore-<version>`）→ 同步 `core/version.json` 与 `core/releases/<version>.md`，下载地址指本仓发布。

## 当前状态

核心 1.0.32 已发布（2026-12-20）：1.0.31 真机反馈轮修复——横屏拉伸与黑屏有声、横屏双转、旋转后触摸断开、TV 应用触摸映射、弹窗遮挡、顶部安全区、系统设置入口、奶牛 32 位控制流、MT 闪退、微信 32 位库误加载、OneApp 启动面、应用名语言匹配。回滚 1.0.31/1.0.30/1.0.28 保留。源码增量已入 `source/`，完整可构建树在 Jonny-Zhou/Husk fork。
