# ZC Droid

ZC Droid 是 zContainer 的安卓转译核心：只取 Husk 的 translation core，让 APK 在 ZC 窗口里经转译运行。Husk 的桌面、商店、QEMU 模拟层和 PS4 层不进入 ZC Droid。

**形态：源码组件，不是模块。** 核心以最小客体包由 ZC 下载安装、宿主内置管理，不走模块挂载，不出现在模块列表。

## 形态

- 核心以最小客体包形态存在，像一张身份证：ZC 靠它识别窗口、启动核心进程；它不上桌面、不占桌面位置（设置→App 里可见，桌面隐藏）。
- APK 的安装、更新、卸载走 ZC 原有路线，和 IPA 一样；ZC Droid 只负责转译运行，不接管 APK 管理。
- ZC 设置中提供安卓核心开关（设置→高级「ZCDroid 设置」）。装 APK 时若未安装核心，ZC 提示安装；卸载核心后不再提示核心更新，再启用时下载最新核心。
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

- 清单地址：`https://raw.githubusercontent.com/Jonny-Zhou/Source/main/ZCDroid/core/version.json`
- 核心更新走整包覆盖：ZC 拉取新版核心包后经自己的安装管线覆盖安装，保留 ZC 侧的 APK 数据。
- 核心包二进制放 GitHub Releases（Jonny-Zhou/Husk 仓 `zcdroid-<version>` tag），`core/releases/` 只放发布索引与说明，避免把大文件塞进 git 历史。

## 当前状态

核心 1.0.16 已发布（2026-12-20）：微信基准轮，补齐微信启动路径框架类（android.system.Os、android.icu 最小实现、RenderNode/ServiceManager 等），微信 8.0.81 arm64 静态核查通过（arm64 崩溃上报库、CSO Java 侧解压、签名真证书）；1.0.15 没声明方向的应用跟随窗口形状重排（MarcoTV 横屏全宽）；1.0.14 方向按应用声明固定；1.0.13 转屏呈现修复与崩溃上报库无操作；1.0.12 权限假授权；1.0.11 横屏误判修复与崩溃诊断心跳。源码增量已入 `source/`，完整可构建树在 Jonny-Zhou/Husk fork。
