# 核心发布区

核心的更新清单与发布索引。

- `version.json`：更新清单。
- `releases/`：每版核心的发布说明索引。核心包等大文件发布于 GitHub Releases，不存入 git 历史。

## 清单约定

- `status`：`not-released` 表示尚未发布；发布后改为 `released`。
- `latest`：当前最新核心版本对象；未发布时为 `null`。
- `releases`：历史版本数组，新版本追加，不删除旧版本记录。
- 每个版本至少包含：`version`、`build`、`date`、`downloadURL`、`size`、`sha256`、`notes`、`patches`。

## 发布命名

- GitHub Release tag：`zcdroid-<version>`
- 核心包资产名：`ZCDroid-<version>.ipa`
- 发布说明文件：`releases/<version>.md`
