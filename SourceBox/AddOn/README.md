# SourceBox（LiveContainer AddOn 插件）

SourceBox 的 LiveContainer 插件形态，和客体 IPA 版共用同一份代码
（界面/逻辑一份，app 入口与 dylib 入口分开，功能同步）。

- 版本：与客体版同步（当前 1.0.97）
- 产物：`SourceBox.dylib`（arm64，iOS 16+）
- 数据目录：LC 容器 `Documents/SourceBox/`

## 安装

1. LC 模块页进 `UIAddOns` 文件夹，导入 `SourceBox.dylib`
   （导入自动签名；同名旧文件先删再导入，导入不会覆盖）。
   手动拷入「文件」App 的，要在模块页该文件夹里点签名。
2. LC 设置 → 插件管理：确认「启用插件」开着，SourceBox 开着；
   关掉内置「源」插件（SourceBox 顶替源 tab，不关会多一个源 tab）。
3. 杀掉 LiveContainer 重开，底部出现「源」tab 即 SourceBox。
   「向 LC 本体注入模块」开不开都不影响插件加载。

tab 没出现时看 LC 容器 `Documents/SourceBox/addon.log`：
constructor 是否到达、宿主身份判定、helper 类、注册结果都在里面。
没有日志文件 = dylib 根本没被加载（查签名/启用状态/文件位置）。

## 更新

第一版不自覆盖更新：有新版时插件内会提示。手动更新时删旧
`Tweaks/UIAddOns/SourceBox.dylib` 后在模块页重新导入新版
（重新签名），再重启 LC。直接覆盖文件不重签会加载失败。

## 构建

`./build-addon.sh` —— 编译客体版同一份共享源码
（`../sourcebox-1074-work/SourceBox/SourceBox/*.swift`，除 @main 入口）
加 `-D SOURCEBOX_ADDON`，入口换 `src/AddOnEntry.swift` +
`src/AddOnConstructor.m`。发新版时同步改
`SourceBoxPaths.addOnVersion/addOnBuild` 与客体版版本号。
