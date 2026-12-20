# 核心源码构成

完整源码 = Husk 上游 + 本目录的增量文件。

- 上游：[Leviidev/Husk](https://github.com/Leviidev/Husk)，钉住提交 `a1c8039`；增量基于 fork `f08b6d1`（核心 1.0.33），增量文件 341 个。
- 增量：本目录下与上游路径一致的文件，覆盖上游即得核心源码；完整清单见 `MANIFEST.txt`（增量文件以 `*` 标记）。

## 增量内容

- `src/app/ZCDroid/`：核心本体（启动、窗口与触摸、日志等）。
- `src/translation-layer/`、`src/translation-layer-next/`、`src/ios-jit/`：转译层与 JIT 相关代码。
- `src/java-framework/`：框架类补齐。
- `src/app/project.yml`：工程配置。
- `scripts/`、`.github/workflows/`：打包脚本与 CI 配置。

## 发布

- 发布索引见 `../core/releases/`，更新清单见 `../core/version.json`。
- 核心包二进制发布于 GitHub Releases，不存入 git 历史。

## 声明

上游 Husk 许可为 GPL-2.0-or-later，许可文本见 `../LICENSE-HUSK-GPL-2.0.txt`，署名见 `../NOTICE.md`。
