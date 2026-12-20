# StikJIT

JIT 载荷组件：在 helper 进程中执行载荷入口，将 StikJIT 挂载到指定的目标 PID。载荷被加载时保持惰性，不在加载时运行逻辑。

## 内容

- `ZCJIT.swift`：载荷入口源码。
- `ZCJIT-Bridging-Header.h`：桥接头。
- `StikJIT.xcframework/`：上游 StikJIT 预编译框架。
- `LICENSE-StikJIT-MPL-2.0.txt`：上游许可文本。

## 声明

上游 StikJIT / StikDebug 许可为 MPL-2.0，许可文本与署名随本目录保留。
