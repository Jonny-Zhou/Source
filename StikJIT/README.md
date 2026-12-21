# StikJIT

JIT 载荷组件：在 helper 进程中执行载荷入口，将 StikJIT 挂载到指定的目标 PID。载荷被加载时保持惰性，不在加载时运行逻辑。

StikJIT 保留在 ZC 内继续使用（2026-12-21 定案：安卓兼容层停开发，StikJIT 不受影响）。本目录与 ZC 内嵌现行版本同步，同步基准见下。

## 内容

- `ZCJIT.swift`：载荷入口源码。
- `ZCJIT-Bridging-Header.h`：桥接头。
- `ZCJIT.framework.module.json`：ZCJIT 模块清单。
- `StikJIT.xcframework/`：上游 StikJIT 预编译框架。
- `zc-host/`：ZC 宿主侧整合源码快照（设置页、更新中心、spawner 与版本钉），路径与 ZC 源码树一致。
- `LICENSE-StikJIT-MPL-2.0.txt`：上游许可文本。

## 同步基准（2026-12-21）

- ZC 源码树：2.0.0.71（安卓线拆除后；附着状态改按最近一次 JIT 客体，本地化键 zc.jit.*）。
- ZCJIT 模块钉：LCTweaks 提交 `e348fa93883fcf83f731eeda572bcecbd1e72fa6`（见 `zc-host/Scripts/zc/zcjit-pin.txt`）。
  - `ZCJIT.swift` SHA-256：`88a7855cb19562e87f70393724a5dd2440edaab7097701dfd394a409f9d3a546`
  - `ZCJIT-Bridging-Header.h` SHA-256：`b0d870930426f52a970ef5e6d1be5911b596061632087803c0a1f64f5f004cef`
  - `ZCJIT.framework.module.json` SHA-256：`ca2c0b074ac08b70b3000fce643a1c594be4dee302d4ebf36f4f632870e66f1f`
- StikJIT.xcframework：2.0.1（build 12，iphoneos27.1 SDK 构建，含 tvOS 17.4 可用性标注），与 ZC `Dependencies/StikJIT.xcframework` 逐文件一致。
  - 框架二进制 SHA-256：`31d70d5ee61351694cc1a1bf40c00acd2da5db30ade5137b382722437d1b73cf`

## 声明

上游 StikJIT / StikDebug 许可为 MPL-2.0，许可文本与署名随本目录保留。
