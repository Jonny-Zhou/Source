# ZC Droid 核心发布区

这里放 ZC Droid 核心的更新清单与发布索引。

- `version.json`：ZC 检查核心更新时读取的清单。字段形状先固定，首个核心发布时填入真实版本、下载地址、大小和 SHA-256。
- `releases/`：每版核心的发布说明索引。核心 IPA 等大文件放 GitHub Releases，不进 git 历史。

## 清单约定

- `status`：`not-released` 表示尚未发布；发布后改为 `released`。
- `latest`：当前最新核心版本对象；未发布时为 `null`。
- `releases`：历史版本数组，新版本追加，不删除旧版本记录。
- 每个版本至少包含：`version`、`build`、`date`、`downloadURL`、`size`、`sha256`、`notes`、`patches`。

## 发布命名

- GitHub Release tag：`zcdroid-<version>`
- 核心包资产名：`ZCDroid-<version>.ipa`
- 发布说明文件：`releases/<version>.md`
