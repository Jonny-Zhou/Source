# ZC Droid 核心源码构成

ZC Droid 核心是**源码组件**，不是模块：核心以最小客体包形态由 ZC 下载安装、宿主内置管理（设置→高级「ZCDroid 设置」），不走模块挂载。

## 源码怎么拼

核心完整源码 = Husk 上游 + 本目录的 ZC Droid 增量：

- 上游：[Leviidev/Husk](https://github.com/Leviidev/Husk)，钉住提交 `a1c8039`（Merge pull request #310）。GPL-2.0，许可文本见 `../LICENSE-HUSK-GPL-2.0.txt`，署名见 `../NOTICE.md`。
- 增量：本目录下 340 个文件（相对上游 `a1c8039`，含核心 1.0.32 的 1.0.31 真机反馈轮（旋转呈现/双转/触摸重注册、TV 触摸映射、弹窗与安全区、奶牛控制流与 GL 启动竞态、MT 竞态与扫描防护、微信 32 位库门与 a32 库面、OneApp 壳启动面）、1.0.31 的 32 位老游戏适配（32 位静态构造函数执行、C++ 运行时与 stdio/zlib/ctype 桥、原生 GLES1 桥、导入与 JNI 槽分离、跨库符号重绑定、指令预算墙钟化、解释器误译修正、JNI V/A 变体与数组区、setjmp 快照）、1.0.30 启动卡死回归修复与 HTTP 默认超时、1.0.29 启动提速、横屏方向、应用互读、旋转稳定性、中文苹方字体、fontScale 与内建设置页；1.0.28 微信 hook 备份头修复、MT 文件框架、视频解码扩展、ES 密度、画面卡住看门狗、兼容加固；1.0.27 加载提速、1.0.26 字段头对齐修复与 ART 头全族复核、1.0.25 VarHandle 字段解析修复；路径与上游仓一致，覆盖即得核心源码。增量内容：
  - `src/app/ZCDroid/`：核心客体本体（启动、launch.json 契约、窗口与触摸、双边缘返回、日志、官方安卓图标）。
  - `src/translation-layer/husk-tl-load.c`、`src/translation-layer-next/`、`src/ios-jit/husk-ios-jit.c`：转译层与 JIT 区域修复（真双映射判定、弱引用保活符号、原生引擎 KEYCODE_BACK 入口）。
  - `src/java-framework/src/android/widget/ProgressBar.java`：框架缺口补丁（indeterminate 空指针）。
  - `src/app/project.yml`：核心客体工程配置（BID `com.jonny.zcdroid`）。
  - `scripts/zcdroid_stage.sh`、`scripts/zcdroid_package.sh`、`.github/workflows/zcdroid.yml`：打包与 CI 发布流水线（ICU 瘦身、门禁、Release 发布）。
- 完整文件清单见 `MANIFEST.txt`（增量文件以 `*` 标记）。

## 完整树与发布

- 完整可构建树：[Jonny-Zhou/Husk](https://github.com/Jonny-Zhou/Husk)（fork），当前头 `b5b31d2`（核心 1.0.32）。本目录增量与该头一致；核心继续演进时，先更新 fork，再同步增量到本目录。
- 核心包二进制：GitHub Releases `zcdroid-<version>`，资产 `ZCDroid-<version>.ipa`。已发布 1.0.0–1.0.32，索引见 `../core/releases/README.md`，更新清单见 `../core/version.json`。
- 核心版本号独立于 ZC 本体；ZC 最低版本要求见 version.json 的 `minimumZCVersion`。

## 同步规则

核心每发一版：fork 提交 → Release 发布 → `core/version.json` 翻新 → 本目录增量同步（重新计算相对上游钉住提交的增量）→ `core/releases/` 补索引。四处对齐才算发布完成。
