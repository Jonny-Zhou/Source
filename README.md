# Source

Jonny 的源码与发布仓。zContainer 生态的自有组件正本都收在这里：下载引擎、内置 JIT、安卓转译核心，以及各应用的源码与发布索引。

## 宝藏（核心组件）

| 目录 | 是什么 | 形态 |
|---|---|---|
| [`DownloadEngine/`](DownloadEngine/) | ZC 与 SourceBox 共用的下载引擎正本：立即开始、边下边爬坡、分段断点续传、停滞看门狗、真后台、单流兜底。下载优化 ZC 全局与盒子一起更新。 | 源码组件 |
| [`StikJIT/`](StikJIT/) | ZC 内置 JIT：ZCJIT 载荷入口源码 + StikJIT 上游载荷（MPL-2.0）。给需要 JIT 的客体开 JIT，不再依赖外部跳转。 | 源码组件（非模块） |
| [`ZCDroid/`](ZCDroid/) | ZC Droid 安卓转译核心：更新清单、发布索引、源码增量（相对 Husk 上游的全部改动）与补丁。核心独立版本号，ZC 按清单下载安装。 | 源码组件（非模块） |

## 应用

| 目录 | 是什么 |
|---|---|
| [`SourceBox/`](SourceBox/) | SourceBox（盒子）软件源应用源码与发布。 |
| [`MimicStore/`](MimicStore/) | MimicStore 源码与发布。 |
| [`AppIDManager/`](AppIDManager/) | App ID 管家源码与发布。 |

## 其他

- `icons/`：各应用与源的图标资产。
- `links/`：跳转链接页（如打开 Classic）。
- `sources/`：软件源相关文件。

## 约定

- 组件正本以本仓为准：改动先落本仓对应目录，再同步到使用方（ZC 本体、盒子、核心 fork）。
- StikJIT 与 ZCDroid 是源码组件，不是模块：不以模块包形态分发，不出现在 ZC 模块列表。
- 大文件（IPA 等）放 GitHub Releases，不进 git 历史；仓内只放源码、清单与索引。
- 上游署名与许可随组件保留：Husk（GPL-2.0）、StikJIT（MPL-2.0）等见各目录许可文件。
