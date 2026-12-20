# Source

源码与发布索引仓。

## 组件

| 目录 | 说明 |
|---|---|
| [`DownCore/`](DownCore/) | 下载引擎源码：多连接分段下载、断点续传、停滞重试、后台交接。 |
| [`StikJIT/`](StikJIT/) | JIT 载荷源码与上游框架。 |
| [`ZCDroid/`](ZCDroid/) | 安卓转译核心的更新清单、发布索引与源码增量。 |

## 应用

| 目录 | 说明 |
|---|---|
| [`SourceBox/`](SourceBox/) | SourceBox 源码。 |
| [`FluxGo/`](FluxGo/) | FluxGo 源码。 |
| [`EraseGo/`](EraseGo/) | EraseGo 源码。 |
| [`MimicStore/`](MimicStore/) | MimicStore 源码。 |
| [`AppIDManager/`](AppIDManager/) | App ID 管家源码。 |

## 其他

- `icons/`：图标资产。
- `links/`：跳转链接页。
- `sources/`：软件源相关文件。

## 声明

- 二进制文件（IPA 等）发布于 GitHub Releases，不存入 git 历史；仓内只放源码、清单与索引。
- 各目录的许可与署名见目录内许可文件。
