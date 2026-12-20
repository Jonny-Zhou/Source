# DownCore 核心发布区

这里放 DownCore 核心的更新清单与发布索引。

- `version.json`：ZC 检查核心更新时读取的清单。字段形状固定，发布时填入真实版本、下载地址、大小和 SHA-256。
- `releases/`：每版核心的发布说明索引。核心 IPA 等大文件放本仓 GitHub Releases，不进 git 历史。
- `publish-request.json`：待发布版本列表。把新版本写进来并推送，即触发 DownCore 发布工作流：从 Husk 构建发布取 IPA，发布到本仓 `downcore-<version>`。

## 清单约定

- `status`：`not-released` 表示尚未发布；发布后改为 `released`。
- `latest`：当前最新核心版本对象；未发布时为 `null`。
- `releases`：历史版本数组，新版本追加，不删除旧版本记录。
- 每个版本至少包含：`version`、`build`、`date`、`downloadURL`、`size`、`sha256`、`notes`、`patches`。

## 发布命名

- GitHub Release tag：`downcore-<version>`
- 核心包资产名：`DownCore-<version>.ipa`
- 发布说明文件：`releases/<version>.md`

## 发布顺序

1. Husk 仓构建，出 `zcdroid-<version>` 构建发布（IPA 与构建报告，作构建记录保留）。
2. 本仓 `releases/<version>.md` 写入发布说明，`publish-request.json` 加入该版本并推送，工作流把 IPA 发布到本仓 `downcore-<version>`。
3. 发布验证通过后同步 `version.json`（`latest`、新条目、下载地址指本仓发布）与本仓 `source/` 源码增量。旧路径 `ZCDroid/core/version.json` 同步同内容，旧版 ZC 切换清单地址后退役。
