# StikJIT（ZC 内置 JIT 组件）

zContainer 内置 JIT 的源码组件。**不是模块**：ZC 2.0.0.29 起移除了自有功能的模块壳，StikJIT 作为宿主内置组件随 ZC 本体加载与发布，本目录存的是它的源码与载荷正本，不再以 `.module.json` 模块包形态分发。

## 内容

- `ZCJIT.swift`：ZC 侧 JIT 载荷入口源码。LiveProcess 在自己的 helper 进程里执行 `ZCJITMain`，把 StikJIT 挂到宿主指定的目标 PID 上；载荷被加载进宿主与客体进程时保持惰性，不在加载时运行任何逻辑。
- `ZCJIT-Bridging-Header.h`：桥接头。
- `StikJIT.xcframework/`：上游 StikJIT 载荷（预编译框架），ZC 打包时随包内置，优先从包内 `Frameworks/` 加载。
- `LICENSE-StikJIT-MPL-2.0.txt`：上游许可文本（MPL-2.0）。

## 上游与署名

- StikJIT / StikDebug 由上游作者（StikDebug 项目）发布，许可 MPL-2.0，本目录保留其许可文本与署名。
- ZC 侧的集成方式（LiveProcess `customPayloadDylib` 通道、DDI 准备、目标 PID 挂载）由 Jonny 的 ZC 线实现，源码即 `ZCJIT.swift`。

## 在 ZC 里的形态

- 显示名：StikJIT（内部名 ZCJIT）。
- 用途：给需要 JIT 的客体（APK 转译核心等）开 JIT，不再依赖外部 StikDebug 跳转。
- 设置入口在 ZC 设置内（宿主内置），不再出现在模块列表。
- 判定纪律：只有真正持有双映射才算 JIT 可用；失败关闭，不误报。

## 同步

本目录是 StikJIT 组件的正本存档。LCTweaks 仓的 `ZCJIT/` 是历史出处，保留不动；后续改动以本目录为准同步回 ZC 本体。
