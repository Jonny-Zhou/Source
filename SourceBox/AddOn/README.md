# SourceBox（LiveContainer AddOn 插件）

SourceBox 的 LiveContainer 插件形态，和客体 IPA 版共用同一份代码
（界面/逻辑一份，app 入口与 dylib 入口分开，功能同步）。

- 版本：与客体版同步（当前 1.0.97）
- 产物：`SourceBox.dylib`（arm64，iOS 16+）
- 数据目录：LC 容器 `Documents/SourceBox/`

## 安装

1. 把 `SourceBox.dylib` 放进 LiveContainer 的 `Documents/Tweaks/UIAddOns/`
   （「文件」App 里 LiveContainer 文件夹，或 LC 模块页导入）。
2. 在 LC 模块页确认它已被签名（导入时自动签；手动拷入的先在模块页签一下）。
3. LC 设置 → 插件管理：确认「启用插件」开着；关掉内置「源」插件
   （SourceBox 顶替源 tab，不关会多一个源 tab）。
4. 重启 LiveContainer，底部出现「源」tab 即 SourceBox。

## 更新

第一版不自覆盖更新：有新版时插件内会提示，手动替换
`Tweaks/UIAddOns/SourceBox.dylib` 后重启 LC。

## 构建

`./build-addon.sh` —— 编译客体版同一份共享源码
（`../sourcebox-1074-work/SourceBox/SourceBox/*.swift`，除 @main 入口）
加 `-D SOURCEBOX_ADDON`，入口换 `src/AddOnEntry.swift` +
`src/AddOnConstructor.m`。发新版时同步改
`SourceBoxPaths.addOnVersion/addOnBuild` 与客体版版本号。
