# ZC Droid 补丁

这里记录 ZC Droid 对 Husk translation core 的框架缺口修复与兼容优化。

## 规则

- 文件名：`NNNN-<short-name>.patch`，同名 `.md` 写根源、影响面和测试方法。
- 补丁尽量小、语义对齐 AOSP、保持可上游；定期与 Husk 上游 rebase。
- 每个补丁注明上游基准提交。当前基准：`a1c8039673101202e96566110d407ff9408cd3a1`。
- 补丁进入核心发布时，在 `../core/releases/<version>.md` 和 `../core/version.json` 的 `patches` 中登记。

## 索引

| 编号 | 补丁 | 状态 | 影响 |
|---|---|---|---|
| 0001 | `0001-progressbar-indeterminate-null.patch` | 已备，未构建发布 | Material Circular/Linear 进度指示器 inflate 崩溃 |
