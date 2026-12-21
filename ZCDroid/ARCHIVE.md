# ZC Droid 封存说明

2026-12-21 定案：ZC 不再做安卓兼容层，ZC Droid 停开发，源码封存于本目录与 Husk fork。本文件为封存快照说明；ZC 宿主侧的安卓入口拆除为后续独立步骤，不在本封存范围内。

## 最终版

- 版本：核心 1.0.45（build 46），最终版，不再发布新核心。
- 发布：https://github.com/Jonny-Zhou/Source/releases/tag/zcdroid-1.0.45
- 资产：`ZCDroid-1.0.45.ipa`，55,751,426 字节，SHA-256 `d3534251007a7a89edd4323724f6a1612ed48e02c3d6d2aeeb0f7e269f0bfcaa`（以发布资产为准，`core/version.json` 已对齐此值）。
- 更新清单：`core/version.json` 的 `latest` 保持 1.0.45 并带停更标记（`archived`）；已装核心的设备仍可按原清单获取 1.0.45，不受封存影响。

## 源码快照

- 完整源码：[Jonny-Zhou/Husk](https://github.com/Jonny-Zhou/Husk) `main` @ `307494707ee39da2bb6ad29015e9802bc55f36d4`（1.0.45 两提交：`d8b029b90cf73a668c345c4ef398043133a9f411` + `3074947`）。
- 本目录 `source/`：相对上游 Leviidev/Husk `a1c8039` 的增量（453 个文件），覆盖上游即得 1.0.45 完整源码；清单见 `source/MANIFEST.txt`，构成说明见 `source/UPSTREAM.md`。
- 补丁记录：`patches/`（0001 进度指示器空指针补丁，已备未构建发布，随封存保留）。
- 构建：Source 仓 `.github/workflows/zcdroid145-build.yml`，成功 run 50777456523；历版 workflow（zcdroid140–144-build.yml）随仓保留，可复现对应版本构建。

## 版本状态

- 回滚保留：1.0.44 / 1.0.43 / 1.0.42 / 1.0.41 / 1.0.40（Source Releases）、1.0.36（Husk Releases）。
- 永不使用：1.0.23 / 1.0.24 / 1.0.25；永不停留 1.0.29；1.0.37–1.0.39 为布局门回归版，已回滚。
- 1.0.45 未经真机验证（CI 构建与本地基准通过）；已知限制：AMediaMuxer 样本内存驻留后写盘、无 H264 编码器（createInputSurface 帧丢弃）、NDK AMediaExtractor 为错误返回桩。

## 保留说明

- StikJIT 不随安卓线封存：保留在 ZC 内继续使用，同步基准见 `../StikJIT/README.md`。
- 本目录与 Husk fork 不删除、不再更新；如需恢复开发，以本快照为起点。
